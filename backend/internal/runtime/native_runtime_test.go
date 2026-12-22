package runtime

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

func TestNativeRuntimePrepareWorkspace(t *testing.T) {
	dataDir := t.TempDir()
	rt := NewNativeRuntime(dataDir)

	srv := &models.GameServer{
		ID:            "srv_neoforge_1",
		Name:          "NeoForge Test",
		TemplateID:    "minecraft-java",
		RuntimeType:   models.RuntimeNative,
		Port:          25565,
		Protocol:      "tcp",
		MaxPlayers:    12,
		MemoryLimitMb: 6144,
		CPULimitCores: 4,
		Config: models.ServerConfig{
			Properties: map[string]string{
				"motd":       "Modded Server",
				"difficulty": "hard",
			},
			EnvVars: map[string]string{
				"TYPE":               "NEOFORGE",
				"VERSION":            "1.21.1",
				"JAVA_VERSION":       "21",
				"MOD_LOADER_VERSION": "21.1.73",
				"MODRINTH_PROJECTS":  "sodium,jei",
				"MEMORY_MIN_MB":      "2048",
				"USE_AIKAR_FLAGS":    "true",
			},
			WhitelistEnabled: true,
		},
	}

	srvDir, err := serverDataDir(dataDir, srv.ID)
	if err != nil {
		t.Fatalf("serverDataDir: %v", err)
	}
	manifest, err := rt.PrepareWorkspace(srvDir, srv)
	if err != nil {
		t.Fatalf("PrepareWorkspace: %v", err)
	}

	if manifest["modLoader"] != "NEOFORGE" || manifest["javaVersion"] != "21" {
		t.Fatalf("unexpected manifest: %+v", manifest)
	}

	// Verify mods/ directory
	if fi, err := os.Stat(filepath.Join(srvDir, "mods")); err != nil || !fi.IsDir() {
		t.Fatalf("mods directory missing: %v", err)
	}

	// Verify eula.txt
	eula, err := os.ReadFile(filepath.Join(srvDir, "eula.txt"))
	if err != nil || !strings.Contains(string(eula), "eula=true") {
		t.Fatalf("bad eula.txt: %q err=%v", string(eula), err)
	}

	// Verify server.properties
	props, err := os.ReadFile(filepath.Join(srvDir, "server.properties"))
	if err != nil || !strings.Contains(string(props), "server-port=25565") || !strings.Contains(string(props), "white-list=true") {
		t.Fatalf("bad server.properties: %q err=%v", string(props), err)
	}

	// Verify user_jvm_args.txt
	jvm, err := os.ReadFile(filepath.Join(srvDir, "user_jvm_args.txt"))
	if err != nil {
		t.Fatalf("read user_jvm_args.txt: %v", err)
	}
	jvmStr := string(jvm)
	if !strings.Contains(jvmStr, "-Xms2048M") || !strings.Contains(jvmStr, "-Xmx6144M") || !strings.Contains(jvmStr, "-XX:+UseG1GC") {
		t.Fatalf("unexpected user_jvm_args.txt: %q", jvmStr)
	}

	// Verify start.bat supports NeoForge win_args.txt
	bat, err := os.ReadFile(filepath.Join(srvDir, "start.bat"))
	if err != nil {
		t.Fatalf("read start.bat: %v", err)
	}
	if !strings.Contains(string(bat), "win_args.txt") || !strings.Contains(string(bat), "@user_jvm_args.txt") {
		t.Fatalf("unexpected start.bat: %q", string(bat))
	}

	// Verify gameforge-manifest.json
	rawManifest, err := os.ReadFile(filepath.Join(srvDir, "gameforge-manifest.json"))
	if err != nil {
		t.Fatalf("read gameforge-manifest.json: %v", err)
	}
	var parsed map[string]any
	if err := json.Unmarshal(rawManifest, &parsed); err != nil {
		t.Fatalf("unmarshal manifest: %v", err)
	}
	if parsed["modrinthProjects"] != "sodium,jei" {
		t.Fatalf("expected modrinthProjects=sodium,jei, got %v", parsed["modrinthProjects"])
	}
}

func TestNativeRuntimeProcessLifecycle(t *testing.T) {
	dataDir := t.TempDir()
	rt := NewNativeRuntime(dataDir)

	srv := &models.GameServer{
		ID:            "srv_native_proc",
		Name:          "Proc Test",
		TemplateID:    "minecraft-java",
		RuntimeType:   models.RuntimeNative,
		MemoryLimitMb: 2048,
		Config: models.ServerConfig{
			StartupCommand: "cat",
			EnvVars: map[string]string{
				"TYPE":         "FORGE",
				"VERSION":      "1.20.1",
				"JAVA_VERSION": "17",
			},
		},
	}

	ctx := context.Background()
	id, err := rt.Start(ctx, srv)
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	if !strings.HasPrefix(id, "native-pid-") {
		t.Fatalf("unexpected container id: %q", id)
	}

	if _, err := rt.SendCommand(ctx, srv, "hello-world"); err != nil {
		t.Fatalf("SendCommand: %v", err)
	}
	time.Sleep(150 * time.Millisecond)

	logs, err := rt.GetLogs(ctx, srv, 50)
	if err != nil {
		t.Fatalf("GetLogs: %v", err)
	}
	foundEcho := false
	for _, l := range logs {
		if strings.Contains(l.Message, "hello-world") && l.Level == models.LogInfo {
			foundEcho = true
		}
	}
	if !foundEcho {
		t.Fatalf("expected echoed hello-world in stdout logs, got %+v", logs)
	}

	if err := rt.Stop(ctx, srv); err != nil {
		t.Fatalf("Stop: %v", err)
	}
}
