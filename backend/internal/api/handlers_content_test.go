package api

import (
	"archive/zip"
	"bytes"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"testing"
)

func buildTestZip(t *testing.T, files map[string]string) []byte {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for name, body := range files {
		w, err := zw.Create(name)
		if err != nil {
			t.Fatalf("create zip entry %s: %v", name, err)
		}
		if _, err := w.Write([]byte(body)); err != nil {
			t.Fatalf("write zip entry %s: %v", name, err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatalf("close zip: %v", err)
	}
	return buf.Bytes()
}

func TestJavaWorldsAndModsLifecycle(t *testing.T) {
	env := newTestEnv(t)
	client := env.server.Client()
	base := env.server.URL

	// Create Java server
	resp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers", env.token, map[string]any{
		"name":          "Java Content Test",
		"templateId":    "minecraft-java",
		"port":          25566,
		"maxPlayers":    10,
		"memoryLimitMb": 2048,
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create java server status = %d", resp.StatusCode)
	}
	var created struct {
		Server struct {
			ID string `json:"id"`
		} `json:"server"`
	}
	decodeBody(t, resp, &created)
	srvID := created.Server.ID

	// Initial list ensures default "world" exists
	initResp := doJSON(t, client, http.MethodGet, base+"/api/v1/servers/"+srvID+"/worlds", env.token, nil)
	if initResp.StatusCode != http.StatusOK {
		t.Fatalf("initial list worlds status = %d", initResp.StatusCode)
	}
	_ = initResp.Body.Close()

	// Create & activate new world
	wResp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers/"+srvID+"/worlds", env.token, map[string]any{
		"name":       "skyblock",
		"seed":       "12345",
		"gameMode":   "survival",
		"difficulty": "hard",
		"activate":   true,
	})
	if wResp.StatusCode != http.StatusCreated {
		t.Fatalf("create world status = %d", wResp.StatusCode)
	}
	_ = wResp.Body.Close()

	// List worlds
	lwResp := doJSON(t, client, http.MethodGet, base+"/api/v1/servers/"+srvID+"/worlds", env.token, nil)
	if lwResp.StatusCode != http.StatusOK {
		t.Fatalf("list worlds status = %d", lwResp.StatusCode)
	}
	var lw struct {
		ActiveWorld string `json:"activeWorld"`
		Worlds      []struct {
			Name   string `json:"name"`
			Active bool   `json:"active"`
		} `json:"worlds"`
	}
	decodeBody(t, lwResp, &lw)
	if lw.ActiveWorld != "skyblock" || len(lw.Worlds) < 2 {
		t.Fatalf("unexpected worlds response: %+v", lw)
	}

	// Cannot delete active world
	delActive := doJSON(t, client, http.MethodDelete, base+"/api/v1/servers/"+srvID+"/worlds/skyblock", env.token, nil)
	if delActive.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 deleting active world, got %d", delActive.StatusCode)
	}
	_ = delActive.Body.Close()

	// Backup world
	bkResp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers/"+srvID+"/worlds/skyblock/backup", env.token, map[string]any{
		"label": "before-boss",
	})
	if bkResp.StatusCode != http.StatusCreated {
		t.Fatalf("backup world status = %d", bkResp.StatusCode)
	}
	_ = bkResp.Body.Close()

	// Upload MOD jar
	upResp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers/"+srvID+"/content/upload", env.token, map[string]any{
		"category":      "mods",
		"fileName":      "sodium-mc1.21.4.jar",
		"contentBase64": base64.StdEncoding.EncodeToString([]byte("PK-fake-jar")),
	})
	if upResp.StatusCode != http.StatusCreated {
		t.Fatalf("upload mod status = %d", upResp.StatusCode)
	}
	var upBody struct {
		Item struct {
			ID       string `json:"id"`
			FileName string `json:"fileName"`
			Enabled  bool   `json:"enabled"`
		} `json:"item"`
	}
	decodeBody(t, upResp, &upBody)
	if !upBody.Item.Enabled {
		t.Fatalf("expected uploaded mod enabled")
	}

	// Toggle MOD off (.disabled)
	tgResp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers/"+srvID+"/content/"+upBody.Item.ID+"/toggle", env.token, nil)
	if tgResp.StatusCode != http.StatusOK {
		t.Fatalf("toggle mod status = %d", tgResp.StatusCode)
	}
	var tgBody struct {
		Item struct {
			ID       string `json:"id"`
			FileName string `json:"fileName"`
			Enabled  bool   `json:"enabled"`
		} `json:"item"`
	}
	decodeBody(t, tgResp, &tgBody)
	if tgBody.Item.Enabled || tgBody.Item.FileName != "sodium-mc1.21.4.jar.disabled" {
		t.Fatalf("unexpected toggled mod: %+v", tgBody.Item)
	}

	// Delete toggled MOD
	delResp := doJSON(t, client, http.MethodDelete, base+"/api/v1/servers/"+srvID+"/content/"+tgBody.Item.ID, env.token, nil)
	if delResp.StatusCode != http.StatusOK {
		t.Fatalf("delete mod status = %d", delResp.StatusCode)
	}
	_ = delResp.Body.Close()
}

func TestBedrockPacksAndMcworldImportAndZipSlip(t *testing.T) {
	env := newTestEnv(t)
	client := env.server.Client()
	base := env.server.URL

	// Create Bedrock server
	resp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers", env.token, map[string]any{
		"name":          "Bedrock Content Test",
		"templateId":    "minecraft-bedrock",
		"port":          19133,
		"maxPlayers":    10,
		"memoryLimitMb": 2048,
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create bedrock server status = %d", resp.StatusCode)
	}
	var created struct {
		Server struct {
			ID string `json:"id"`
		} `json:"server"`
	}
	decodeBody(t, resp, &created)
	srvID := created.Server.ID

	// Build real Bedrock BP .mcpack with manifest.json
	manifest := `{"format_version":2,"header":{"name":"Custom Sword BP","description":"Adds custom sword","uuid":"11111111-2222-3333-4444-555555555555","version":[1,2,0]},"modules":[{"type":"data","uuid":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee","version":[1,2,0]}]}`
	bpZip := buildTestZip(t, map[string]string{
		"manifest.json":    manifest,
		"items/sword.json": `{}`,
	})
	upResp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers/"+srvID+"/content/upload", env.token, map[string]any{
		"category":      "behavior_packs",
		"fileName":      "custom_sword.mcpack",
		"contentBase64": base64.StdEncoding.EncodeToString(bpZip),
	})
	if upResp.StatusCode != http.StatusCreated {
		t.Fatalf("upload bp status = %d", upResp.StatusCode)
	}
	var upBody struct {
		Item struct {
			ID       string `json:"id"`
			Name     string `json:"name"`
			PackUUID string `json:"packUuid"`
			Enabled  bool   `json:"enabled"`
		} `json:"item"`
	}
	decodeBody(t, upResp, &upBody)
	if !upBody.Item.Enabled || upBody.Item.PackUUID != "11111111-2222-3333-4444-555555555555" {
		t.Fatalf("unexpected bedrock bp: %+v", upBody.Item)
	}

	// Verify world_behavior_packs.json was written automatically
	bpRefPath := filepath.Join(env.dataDir, "servers", srvID, "worlds", "Bedrock level", "world_behavior_packs.json")
	rawRefs, err := os.ReadFile(bpRefPath)
	if err != nil {
		t.Fatalf("expected world_behavior_packs.json: %v", err)
	}
	var refs []bedrockPackRef
	if err := json.Unmarshal(rawRefs, &refs); err != nil || len(refs) != 1 {
		t.Fatalf("unexpected world_behavior_packs.json: %s (err=%v)", string(rawRefs), err)
	}

	// Toggle BP off -> should clear world_behavior_packs.json
	tgResp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers/"+srvID+"/content/"+upBody.Item.ID+"/toggle", env.token, nil)
	if tgResp.StatusCode != http.StatusOK {
		t.Fatalf("toggle bp status = %d", tgResp.StatusCode)
	}
	_ = tgResp.Body.Close()
	rawRefs, _ = os.ReadFile(bpRefPath)
	_ = json.Unmarshal(rawRefs, &refs)
	if len(refs) != 0 {
		t.Fatalf("expected world_behavior_packs.json emptied after toggle off, got %s", string(rawRefs))
	}

	// Import .mcworld
	mcworldZip := buildTestZip(t, map[string]string{
		"levelname.txt": "Island Adventure",
		"level.dat":     "fake-level-dat",
	})
	impResp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers/"+srvID+"/worlds/import", env.token, map[string]any{
		"worldName":     "island",
		"fileName":      "island.mcworld",
		"contentBase64": base64.StdEncoding.EncodeToString(mcworldZip),
		"activate":      false,
	})
	if impResp.StatusCode != http.StatusCreated {
		t.Fatalf("import mcworld status = %d", impResp.StatusCode)
	}
	_ = impResp.Body.Close()

	// Reject zip-slip attempt
	badZip := buildTestZip(t, map[string]string{
		"../evil.txt": "boom",
	})
	badResp := doJSON(t, client, http.MethodPost, base+"/api/v1/servers/"+srvID+"/worlds/import", env.token, map[string]any{
		"worldName":     "evil",
		"fileName":      "evil.mcworld",
		"contentBase64": base64.StdEncoding.EncodeToString(badZip),
	})
	if badResp.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 on zip-slip archive, got %d", badResp.StatusCode)
	}
	_ = badResp.Body.Close()
}
