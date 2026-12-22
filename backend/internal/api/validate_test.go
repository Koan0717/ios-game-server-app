package api

import (
	"net/http"
	"testing"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

func TestValidateNumericProperties(t *testing.T) {
	bad := []string{"２０", "abc", "", "-5", "0", "1.5", "20人", "１0"}
	for _, v := range bad {
		if err := validateNumericProperties(map[string]string{"max-players": v}); err == nil {
			t.Errorf("max-players %q should be rejected", v)
		}
	}
	for _, v := range []string{"1", "20", " 30 ", "200"} {
		if err := validateNumericProperties(map[string]string{"max-players": v}); err != nil {
			t.Errorf("max-players %q should be accepted: %v", v, err)
		}
	}
	if err := validateNumericProperties(map[string]string{"view-distance": "0", "motd": "１２３"}); err != nil {
		t.Errorf("view-distance 0 and free-text motd must be accepted: %v", err)
	}
}

func TestConfigAndCreateRejectFullWidthNumbers(t *testing.T) {
	env := newTestEnv(t)
	c := env.server.Client()

	resp := doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers", env.token, map[string]any{
		"name": "V", "templateId": "minecraft-java", "properties": map[string]string{"max-players": "２０"},
	})
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("create with full-width max-players: status = %d, want 400", resp.StatusCode)
	}

	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers", env.token, map[string]any{
		"name": "V", "templateId": "minecraft-java", "maxPlayers": 20,
	})
	var created struct {
		Server models.GameServer `json:"server"`
	}
	decodeBody(t, resp, &created)
	url := env.server.URL + "/api/v1/servers/" + created.Server.ID + "/config"

	resp = doJSON(t, c, http.MethodPut, url, env.token, map[string]any{"properties": map[string]string{"max-players": "３０"}})
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("PUT full-width max-players: status = %d, want 400", resp.StatusCode)
	}
	resp = doJSON(t, c, http.MethodGet, url, env.token, nil)
	var got struct {
		Config models.ServerConfig `json:"config"`
	}
	decodeBody(t, resp, &got)
	if got.Config.Properties["max-players"] == "３０" {
		t.Fatal("rejected value must not be stored")
	}

	resp = doJSON(t, c, http.MethodPut, url, env.token, map[string]any{"properties": map[string]string{"max-players": "30"}})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT valid max-players: status = %d, want 200", resp.StatusCode)
	}
}
