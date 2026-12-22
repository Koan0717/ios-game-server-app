package api

import (
	"net/http"
	"testing"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

// PUT /config must only change the fields present in the body.
func TestUpdateConfigPartial(t *testing.T) {
	env := newTestEnv(t)
	c := env.server.Client()

	resp := doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers", env.token, map[string]any{
		"name": "Partial", "templateId": "minecraft-java", "maxPlayers": 20,
		"memoryLimitMb": 2048, "cpuLimitCores": 1,
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create status = %d", resp.StatusCode)
	}
	var created struct {
		Server models.GameServer `json:"server"`
	}
	decodeBody(t, resp, &created)
	url := env.server.URL + "/api/v1/servers/" + created.Server.ID + "/config"

	put := func(body map[string]any) (cfg models.ServerConfig, srv models.GameServer) {
		t.Helper()
		resp := doJSON(t, c, http.MethodPut, url, env.token, body)
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("PUT config status = %d", resp.StatusCode)
		}
		var out struct {
			Config models.ServerConfig `json:"config"`
			Server models.GameServer   `json:"server"`
		}
		decodeBody(t, resp, &out)
		return out.Config, out.Server
	}

	// Seed a full config.
	put(map[string]any{
		"properties":       map[string]string{"motd": "Hi", "max-players": "20"},
		"envVars":          map[string]string{"DIFFICULTY": "hard"},
		"volumeMounts":     []string{"/a:/b"},
		"startupCommand":   "run.sh",
		"whitelistEnabled": true,
		"whitelist":        []string{"Steve"},
		"autoSleep":        map[string]any{"enabled": true, "idleMinutes": 10, "sleepStartHour": 2, "sleepEndHour": 6},
	})

	// Update max-players only (as the app does).
	cfg, srv := put(map[string]any{"properties": map[string]string{"motd": "Hi", "max-players": "30"}})
	if srv.MaxPlayers != 30 || cfg.Properties["max-players"] != "30" {
		t.Fatalf("max-players not updated: %+v", cfg.Properties)
	}
	if cfg.EnvVars["DIFFICULTY"] != "hard" || len(cfg.VolumeMounts) != 1 || cfg.StartupCommand != "run.sh" ||
		!cfg.WhitelistEnabled || len(cfg.Whitelist) != 1 || !cfg.AutoSleep.Enabled || cfg.AutoSleep.IdleMinutes != 10 {
		t.Fatalf("omitted fields were not preserved: %+v", cfg)
	}

	// Nested autoSleep: change one field, keep the rest.
	cfg, _ = put(map[string]any{"autoSleep": map[string]any{"idleMinutes": 45}})
	if cfg.AutoSleep.IdleMinutes != 45 || !cfg.AutoSleep.Enabled || cfg.AutoSleep.SleepEndHour != 6 {
		t.Fatalf("autoSleep partial update wrong: %+v", cfg.AutoSleep)
	}

	// Explicit empty / false values still clear the field.
	cfg, _ = put(map[string]any{"envVars": map[string]string{}, "whitelistEnabled": false, "startupCommand": ""})
	if len(cfg.EnvVars) != 0 || cfg.WhitelistEnabled || cfg.StartupCommand != "" {
		t.Fatalf("explicit clear did not apply: %+v", cfg)
	}
	if cfg.Properties["motd"] != "Hi" || len(cfg.Whitelist) != 1 {
		t.Fatalf("unrelated fields changed on clear: %+v", cfg)
	}

	// The change is visible via GET too.
	resp = doJSON(t, c, http.MethodGet, url, env.token, nil)
	var got struct {
		Config models.ServerConfig `json:"config"`
	}
	decodeBody(t, resp, &got)
	if got.Config.Properties["max-players"] != "30" {
		t.Fatalf("GET config mismatch: %+v", got.Config)
	}
}
