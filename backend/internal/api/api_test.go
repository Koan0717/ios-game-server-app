package api

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"

	"github.com/koan0717/ios-game-server-app/backend/internal/auth"
	"github.com/koan0717/ios-game-server-app/backend/internal/config"
	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/monitor"
	"github.com/koan0717/ios-game-server-app/backend/internal/runtime"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
)

type testEnv struct {
	server  *httptest.Server
	token   string
	dataDir string
	mon     *monitor.Monitor
}

func newTestEnv(t *testing.T, opts ...func(*config.Config)) *testEnv {
	t.Helper()
	dataDir := t.TempDir()
	cfg := &config.Config{
		Port:        "8080",
		DataDir:     dataDir,
		JWTSecret:   "test-secret-key-for-unit-tests-123456",
		RuntimeMode: "mock",
		PublicHost:  "127.0.0.1",
		DockerSock:  "/nonexistent/docker.sock",
	}
	for _, opt := range opts {
		opt(cfg)
	}
	mgr := runtime.NewManager("mock", cfg.DockerSock, cfg.DataDir)
	st, err := store.Open(store.Options{
		DataDir:         cfg.DataDir,
		Port:            cfg.Port,
		PublicHost:      cfg.PublicHost,
		DockerAvailable: false,
		RuntimeMode:     mgr.ContainerMode(),
	})
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	authSvc := auth.NewService(cfg.JWTSecret)
	mon := monitor.New(st, mgr, 50*time.Millisecond)
	apiSrv := NewServer(cfg, st, authSvc, mgr, mon)
	ts := httptest.NewServer(apiSrv)
	t.Cleanup(func() {
		mon.Stop()
		ts.Close()
	})

	// Login with seeded demo user.
	res := doJSON(t, ts.Client(), http.MethodPost, ts.URL+"/api/v1/auth/login", "", map[string]string{
		"email":    store.DemoEmail,
		"password": store.DemoPass,
	})
	if res.StatusCode != http.StatusOK {
		t.Fatalf("demo login failed: HTTP %d", res.StatusCode)
	}
	var loginBody struct {
		Token string      `json:"token"`
		User  models.User `json:"user"`
	}
	decodeBody(t, res, &loginBody)
	if loginBody.Token == "" || loginBody.User.Email != store.DemoEmail {
		t.Fatalf("unexpected login response: %+v", loginBody)
	}

	return &testEnv{
		server:  ts,
		token:   loginBody.Token,
		dataDir: dataDir,
		mon:     mon,
	}
}

func doJSON(t *testing.T, client *http.Client, method, url, token string, body any) *http.Response {
	t.Helper()
	var r io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			t.Fatalf("marshal request body: %v", err)
		}
		r = bytes.NewReader(b)
	}
	req, err := http.NewRequest(method, url, r)
	if err != nil {
		t.Fatalf("new request: %v", err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := client.Do(req)
	if err != nil {
		t.Fatalf("%s %s failed: %v", method, url, err)
	}
	return resp
}

func decodeBody(t *testing.T, resp *http.Response, dst any) {
	t.Helper()
	defer resp.Body.Close()
	if err := json.NewDecoder(resp.Body).Decode(dst); err != nil {
		t.Fatalf("decode response body: %v", err)
	}
}

func TestHealthAuthAndTemplates(t *testing.T) {
	env := newTestEnv(t)
	c := env.server.Client()

	// Health (public)
	resp := doJSON(t, c, http.MethodGet, env.server.URL+"/api/v1/health", "", nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("health status = %d", resp.StatusCode)
	}
	var health models.HealthResponse
	decodeBody(t, resp, &health)
	if health.Status != "ok" || health.RuntimeMode != "mock" {
		t.Fatalf("unexpected health: %+v", health)
	}

	// Register new user
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/auth/register", "", map[string]string{
		"email":       "alice@gameforge.app",
		"password":    "secret123",
		"displayName": "Alice",
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("register status = %d", resp.StatusCode)
	}
	var reg struct {
		Token string      `json:"token"`
		User  models.User `json:"user"`
	}
	decodeBody(t, resp, &reg)
	if reg.Token == "" || reg.User.DisplayName != "Alice" {
		t.Fatalf("unexpected register response: %+v", reg)
	}

	// GET /auth/me requires token
	resp = doJSON(t, c, http.MethodGet, env.server.URL+"/api/v1/auth/me", "", nil)
	resp.Body.Close()
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 without token, got %d", resp.StatusCode)
	}
	resp = doJSON(t, c, http.MethodGet, env.server.URL+"/api/v1/auth/me", reg.Token, nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("me status = %d", resp.StatusCode)
	}
	var me struct {
		User models.User `json:"user"`
	}
	decodeBody(t, resp, &me)
	if me.User.Email != "alice@gameforge.app" {
		t.Fatalf("unexpected me user: %+v", me.User)
	}

	// Templates (public, all 8)
	resp = doJSON(t, c, http.MethodGet, env.server.URL+"/api/v1/templates", "", nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("templates status = %d", resp.StatusCode)
	}
	var tplResp struct {
		Templates []models.GameTemplate `json:"templates"`
	}
	decodeBody(t, resp, &tplResp)
	expected := map[string]bool{
		"minecraft-java":    false,
		"minecraft-bedrock": false,
		"palworld":          false,
		"terraria":          false,
		"valheim":           false,
		"factorio":          false,
		"custom-docker":     false,
		"lan-room":          false,
	}
	for _, tpl := range tplResp.Templates {
		if _, ok := expected[tpl.ID]; ok {
			expected[tpl.ID] = true
		}
	}
	if len(tplResp.Templates) != 8 {
		t.Fatalf("expected 8 templates, got %d", len(tplResp.Templates))
	}
	for id, found := range expected {
		if !found {
			t.Fatalf("missing template %q", id)
		}
	}
}

func TestHostsCRUDAndPing(t *testing.T) {
	env := newTestEnv(t)
	c := env.server.Client()

	// List hosts includes host_local
	resp := doJSON(t, c, http.MethodGet, env.server.URL+"/api/v1/hosts", env.token, nil)
	var listResp struct {
		Hosts []models.HostNode `json:"hosts"`
	}
	decodeBody(t, resp, &listResp)
	if len(listResp.Hosts) != 1 || listResp.Hosts[0].ID != store.LocalHostID {
		t.Fatalf("expected seeded local host, got %+v", listResp.Hosts)
	}

	// Ping local host
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/hosts/"+store.LocalHostID+"/ping", env.token, nil)
	var ping models.HostPingResult
	decodeBody(t, resp, &ping)
	if !ping.Reachable || ping.RuntimeMode != "mock" {
		t.Fatalf("unexpected local ping: %+v", ping)
	}

	// Create remote host pointing at test server itself for a real HTTP ping
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/hosts", env.token, map[string]any{
		"name":    "Tokyo Node",
		"baseUrl": env.server.URL,
		"region":  "ap-northeast-1",
		"tags":    []string{"prod", "ssd"},
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create host status = %d", resp.StatusCode)
	}
	var created struct {
		Host models.HostNode `json:"host"`
	}
	decodeBody(t, resp, &created)
	hostID := created.Host.ID

	// Ping remote host
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/hosts/"+hostID+"/ping", env.token, nil)
	var remotePing models.HostPingResult
	decodeBody(t, resp, &remotePing)
	if !remotePing.Reachable {
		t.Fatalf("expected remote ping reachable, got %+v", remotePing)
	}

	// Update host
	resp = doJSON(t, c, http.MethodPut, env.server.URL+"/api/v1/hosts/"+hostID, env.token, map[string]any{
		"name": "Tokyo Node 2",
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("update host status = %d", resp.StatusCode)
	}
	var updated struct {
		Host models.HostNode `json:"host"`
	}
	decodeBody(t, resp, &updated)
	if updated.Host.Name != "Tokyo Node 2" {
		t.Fatalf("expected updated name, got %s", updated.Host.Name)
	}

	// Deleting local host fails
	resp = doJSON(t, c, http.MethodDelete, env.server.URL+"/api/v1/hosts/"+store.LocalHostID, env.token, nil)
	resp.Body.Close()
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 deleting local host, got %d", resp.StatusCode)
	}

	// Delete remote host
	resp = doJSON(t, c, http.MethodDelete, env.server.URL+"/api/v1/hosts/"+hostID, env.token, nil)
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("delete host status = %d", resp.StatusCode)
	}
}

func TestServerFullLifecycleAndWSConsole(t *testing.T) {
	env := newTestEnv(t)
	c := env.server.Client()

	// Create Minecraft server
	resp := doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers", env.token, map[string]any{
		"name":          "Test SMP",
		"templateId":    "minecraft-java",
		"maxPlayers":    20,
		"memoryLimitMb": 4096,
		"cpuLimitCores": 2,
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create server status = %d", resp.StatusCode)
	}
	var srvResp struct {
		Server models.GameServer `json:"server"`
	}
	decodeBody(t, resp, &srvResp)
	srvID := srvResp.Server.ID

	// Start server
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers/"+srvID+"/start", env.token, nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("start status = %d", resp.StatusCode)
	}
	decodeBody(t, resp, &srvResp)
	if srvResp.Server.Status != models.StatusRunning {
		t.Fatalf("expected running, got %s", srvResp.Server.Status)
	}

	// WS Console check
	wsURL := "ws" + strings.TrimPrefix(env.server.URL, "http") + "/api/v1/servers/" + srvID + "/console?token=" + env.token
	wsConn, _, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err != nil {
		t.Fatalf("dial console ws: %v", err)
	}
	defer wsConn.Close()
	_ = wsConn.SetReadDeadline(time.Now().Add(3 * time.Second))
	var firstEv models.ConsoleEvent
	if err := wsConn.ReadJSON(&firstEv); err != nil {
		t.Fatalf("read ws status event: %v", err)
	}
	if firstEv.Type != "status" || firstEv.Status != models.StatusRunning {
		t.Fatalf("unexpected initial ws event: %+v", firstEv)
	}

	// Commands & Whitelist
	for _, tc := range []struct {
		cmd      string
		contains string
	}{
		{"help", "whitelist"},
		{"list", "Steve"},
		{"say Hello Players", "Hello Players"},
		{"op Steve", "operator"},
		{"deop Steve", "no longer"},
		{"whitelist on", "turned on"},
		{"whitelist add Notch", "Added Notch"},
		{"whitelist list", "Notch"},
		{"whitelist remove Notch", "Removed Notch"},
		{"save-all", "Saved"},
		{"time set day", "day"},
		{"kick Alex", "Kicked Alex"},
	} {
		resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers/"+srvID+"/command", env.token, map[string]string{
			"command": tc.cmd,
		})
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("command %q failed: HTTP %d", tc.cmd, resp.StatusCode)
		}
		var cmdOut struct {
			Output string `json:"output"`
		}
		decodeBody(t, resp, &cmdOut)
		if !strings.Contains(cmdOut.Output, tc.contains) {
			t.Fatalf("command %q output %q does not contain %q", tc.cmd, cmdOut.Output, tc.contains)
		}
	}

	// Logs & Metrics
	resp = doJSON(t, c, http.MethodGet, env.server.URL+"/api/v1/servers/"+srvID+"/logs?tail=50", env.token, nil)
	var logResp struct {
		Logs []models.ConsoleLogEntry `json:"logs"`
	}
	decodeBody(t, resp, &logResp)
	if len(logResp.Logs) < 5 {
		t.Fatalf("expected logs, got %d", len(logResp.Logs))
	}

	env.mon.Tick(t.Context())
	resp = doJSON(t, c, http.MethodGet, env.server.URL+"/api/v1/servers/"+srvID+"/metrics", env.token, nil)
	var metResp struct {
		Current models.MetricsPoint   `json:"current"`
		History []models.MetricsPoint `json:"history"`
		Players []models.OnlinePlayer `json:"players"`
	}
	decodeBody(t, resp, &metResp)
	if len(metResp.History) == 0 || metResp.Current.MemoryLimitMb != 4096 {
		t.Fatalf("unexpected metrics: %+v", metResp)
	}

	// Config & Whitelist PUT/GET
	newCfg := models.ServerConfig{
		Properties:       map[string]string{"motd": "Updated MOTD", "max-players": "25"},
		EnvVars:          map[string]string{"DIFFICULTY": "hard"},
		VolumeMounts:     []string{},
		WhitelistEnabled: true,
		Whitelist:        []string{"Steve", "Yuki"},
		AutoSleep:        models.AutoSleepConfig{Enabled: true, IdleMinutes: 10, SleepStartHour: 2, SleepEndHour: 6},
	}
	resp = doJSON(t, c, http.MethodPut, env.server.URL+"/api/v1/servers/"+srvID+"/config", env.token, newCfg)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("update config status = %d", resp.StatusCode)
	}
	var cfgResp struct {
		Config models.ServerConfig `json:"config"`
		Server models.GameServer   `json:"server"`
	}
	decodeBody(t, resp, &cfgResp)
	if !cfgResp.Config.WhitelistEnabled || len(cfgResp.Config.Whitelist) != 2 || cfgResp.Server.MaxPlayers != 25 {
		t.Fatalf("unexpected updated config: %+v", cfgResp)
	}

	// Backup create, list, restore, delete
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers/"+srvID+"/backups", env.token, map[string]string{
		"label": "pre-upgrade",
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create backup status = %d", resp.StatusCode)
	}
	var bkpResp struct {
		Backup models.BackupRecord `json:"backup"`
	}
	decodeBody(t, resp, &bkpResp)
	if bkpResp.Backup.SizeBytes <= 0 {
		t.Fatalf("expected non-empty tar.gz backup, got %+v", bkpResp.Backup)
	}
	if _, err := os.Stat(bkpResp.Backup.FilePath); err != nil {
		t.Fatalf("backup archive missing on disk: %v", err)
	}

	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers/"+srvID+"/backups/"+bkpResp.Backup.ID+"/restore", env.token, nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("restore backup status = %d", resp.StatusCode)
	}
	resp.Body.Close()

	resp = doJSON(t, c, http.MethodDelete, env.server.URL+"/api/v1/servers/"+srvID+"/backups/"+bkpResp.Backup.ID, env.token, nil)
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("delete backup status = %d", resp.StatusCode)
	}

	// Restart, Stop, Delete
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers/"+srvID+"/restart", env.token, nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("restart status = %d", resp.StatusCode)
	}
	resp.Body.Close()

	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers/"+srvID+"/stop", env.token, nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("stop status = %d", resp.StatusCode)
	}
	decodeBody(t, resp, &srvResp)
	if srvResp.Server.Status != models.StatusStopped {
		t.Fatalf("expected stopped, got %s", srvResp.Server.Status)
	}

	resp = doJSON(t, c, http.MethodDelete, env.server.URL+"/api/v1/servers/"+srvID, env.token, nil)
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("delete server status = %d", resp.StatusCode)
	}
}

func TestCustomDockerCreation(t *testing.T) {
	env := newTestEnv(t)
	c := env.server.Client()

	// Missing dockerImage rejected
	resp := doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers", env.token, map[string]any{
		"name":          "Bad Custom",
		"templateId":    "custom-docker",
		"maxPlayers":    8,
		"memoryLimitMb": 512,
		"cpuLimitCores": 1,
	})
	resp.Body.Close()
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 when custom-docker lacks dockerImage, got %d", resp.StatusCode)
	}

	// Valid custom-docker creation
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers", env.token, map[string]any{
		"name":           "Modded Sandbox",
		"templateId":     "custom-docker",
		"dockerImage":    "ghcr.io/example/custom-game",
		"dockerTag":      "1.2.0",
		"port":           9001,
		"protocol":       "tcp+udp",
		"maxPlayers":     12,
		"memoryLimitMb":  1024,
		"cpuLimitCores":  1.5,
		"envVars":        map[string]string{"FOO": "bar"},
		"volumeMounts":   []string{"/srv/mods:/mods:ro"},
		"startupCommand": "./server --port 9001",
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("custom-docker create status = %d", resp.StatusCode)
	}
	var out struct {
		Server models.GameServer `json:"server"`
	}
	decodeBody(t, resp, &out)
	if out.Server.DockerImage != "ghcr.io/example/custom-game" || out.Server.DockerTag != "1.2.0" || out.Server.Config.StartupCommand != "./server --port 9001" {
		t.Fatalf("unexpected custom-docker server: %+v", out.Server)
	}
}

func TestLanRoomWebSocketJoinChatReadyStart(t *testing.T) {
	env := newTestEnv(t)
	c := env.server.Client()

	// Create LAN room server
	resp := doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers", env.token, map[string]any{
		"name":          "Friday Party Lobby",
		"templateId":    "lan-room",
		"maxPlayers":    8,
		"memoryLimitMb": 128,
		"cpuLimitCores": 0.5,
	})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create lan-room status = %d", resp.StatusCode)
	}
	var created struct {
		Server models.GameServer `json:"server"`
	}
	decodeBody(t, resp, &created)
	roomID := created.Server.ID
	if created.Server.RuntimeType != models.RuntimeRoom {
		t.Fatalf("expected runtimeType=room, got %s", created.Server.RuntimeType)
	}

	// Start room
	resp = doJSON(t, c, http.MethodPost, env.server.URL+"/api/v1/servers/"+roomID+"/start", env.token, nil)
	resp.Body.Close()

	// Connect Alice & Bob via WebSocket
	baseWS := "ws" + strings.TrimPrefix(env.server.URL, "http") + "/api/v1/rooms/" + roomID + "/ws"
	alice, _, err := websocket.DefaultDialer.Dial(baseWS+"?player=Alice", nil)
	if err != nil {
		t.Fatalf("alice dial: %v", err)
	}
	defer alice.Close()
	_ = alice.SetReadDeadline(time.Now().Add(3 * time.Second))

	var snap map[string]any
	if err := alice.ReadJSON(&snap); err != nil {
		t.Fatalf("alice snapshot read: %v", err)
	}
	code, _ := snap["roomCode"].(string)
	if len(code) != 6 {
		t.Fatalf("expected 6-char roomCode, got %q", code)
	}

	// Drain Alice's join event
	var ev map[string]any
	_ = alice.ReadJSON(&ev)

	bob, _, err := websocket.DefaultDialer.Dial(baseWS+"?player=Bob", nil)
	if err != nil {
		t.Fatalf("bob dial: %v", err)
	}
	defer bob.Close()
	_ = bob.SetReadDeadline(time.Now().Add(3 * time.Second))
	// Drain Bob snapshot + join
	_ = bob.ReadJSON(&snap)
	_ = bob.ReadJSON(&ev)
	// Drain Bob join on Alice
	_ = alice.ReadJSON(&ev)
	if ev["type"] != "join" {
		t.Fatalf("expected Alice to see Bob join, got %+v", ev)
	}

	// Alice sends chat
	if err := alice.WriteJSON(map[string]any{"type": "chat", "text": "Ready to play?"}); err != nil {
		t.Fatalf("alice chat write: %v", err)
	}
	_ = bob.ReadJSON(&ev)
	if ev["type"] != "chat" {
		t.Fatalf("expected Bob to receive chat frame, got %+v", ev)
	}
	msgMap, _ := ev["message"].(map[string]any)
	if msgMap["text"] != "Ready to play?" || msgMap["sender"] != "Alice" {
		t.Fatalf("unexpected chat message: %+v", msgMap)
	}

	// Bob marks ready
	if err := bob.WriteJSON(map[string]any{"type": "ready", "ready": true}); err != nil {
		t.Fatalf("bob ready write: %v", err)
	}
	_ = alice.ReadJSON(&ev) // drain alice's own chat echo
	_ = alice.ReadJSON(&ev) // bob ready
	if ev["type"] != "ready" {
		t.Fatalf("expected ready event, got %+v", ev)
	}

	// Alice starts the game
	if err := alice.WriteJSON(map[string]any{"type": "start"}); err != nil {
		t.Fatalf("alice start write: %v", err)
	}
	_ = bob.ReadJSON(&ev) // drain bob ready echo
	_ = bob.ReadJSON(&ev) // start event
	if ev["type"] != "start" || ev["state"] != models.RoomStatePlaying {
		t.Fatalf("expected start playing event, got %+v", ev)
	}

	// Verify REST snapshot
	resp = doJSON(t, c, http.MethodGet, env.server.URL+"/api/v1/rooms/"+roomID, env.token, nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("get room status = %d", resp.StatusCode)
	}
	var roomState models.RoomStateResponse
	decodeBody(t, resp, &roomState)
	if roomState.RoomCode != code || roomState.State != models.RoomStatePlaying || len(roomState.Players) != 2 {
		t.Fatalf("unexpected room state: %+v", roomState)
	}
}

func TestWebDirServing(t *testing.T) {
	dataDir := t.TempDir()
	webDir := t.TempDir()

	indexContent := "<!doctype html><html><body>GameForge SPA</body></html>"
	helloContent := "hello-static"
	if err := os.WriteFile(filepath.Join(webDir, "index.html"), []byte(indexContent), 0o644); err != nil {
		t.Fatalf("write index.html: %v", err)
	}
	if err := os.WriteFile(filepath.Join(webDir, "hello.txt"), []byte(helloContent), 0o644); err != nil {
		t.Fatalf("write hello.txt: %v", err)
	}

	cfg := &config.Config{
		Port:        "8080",
		DataDir:     dataDir,
		JWTSecret:   "test-secret-key-for-webdir-tests-12345",
		RuntimeMode: "mock",
		PublicHost:  "127.0.0.1",
		DockerSock:  "/nonexistent/docker.sock",
		WebDir:      webDir,
	}
	mgr := runtime.NewManager("mock", cfg.DockerSock, cfg.DataDir)
	st, err := store.Open(store.Options{
		DataDir:         cfg.DataDir,
		Port:            cfg.Port,
		PublicHost:      cfg.PublicHost,
		DockerAvailable: false,
		RuntimeMode:     mgr.ContainerMode(),
	})
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	authSvc := auth.NewService(cfg.JWTSecret)
	mon := monitor.New(st, mgr, 50*time.Millisecond)
	apiSrv := NewServer(cfg, st, authSvc, mgr, mon)
	ts := httptest.NewServer(apiSrv)
	defer func() {
		mon.Stop()
		ts.Close()
	}()

	c := ts.Client()

	// Root serves index.html
	resp, err := c.Get(ts.URL + "/")
	if err != nil {
		t.Fatalf("GET /: %v", err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || !strings.Contains(string(body), "GameForge SPA") {
		t.Fatalf("GET / unexpected response: %d %q", resp.StatusCode, string(body))
	}

	// Static file serves hello.txt
	resp, err = c.Get(ts.URL + "/hello.txt")
	if err != nil {
		t.Fatalf("GET /hello.txt: %v", err)
	}
	body, _ = io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || string(body) != helloContent {
		t.Fatalf("GET /hello.txt unexpected response: %d %q", resp.StatusCode, string(body))
	}

	// Unknown SPA route falls back to index.html
	resp, err = c.Get(ts.URL + "/servers/abc")
	if err != nil {
		t.Fatalf("GET /servers/abc: %v", err)
	}
	body, _ = io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || !strings.Contains(string(body), "GameForge SPA") {
		t.Fatalf("GET /servers/abc unexpected response: %d %q", resp.StatusCode, string(body))
	}

	// API route still returns 200 JSON
	resp, err = c.Get(ts.URL + "/api/v1/health")
	if err != nil {
		t.Fatalf("GET /api/v1/health: %v", err)
	}
	if resp.StatusCode != http.StatusOK || !strings.Contains(resp.Header.Get("Content-Type"), "application/json") {
		t.Fatalf("GET /api/v1/health unexpected response: %d %q", resp.StatusCode, resp.Header.Get("Content-Type"))
	}
	resp.Body.Close()

	// Unknown API route returns JSON 404 (not index.html)
	resp, err = c.Get(ts.URL + "/api/v1/nonexistent")
	if err != nil {
		t.Fatalf("GET /api/v1/nonexistent: %v", err)
	}
	body, _ = io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusNotFound || !strings.Contains(resp.Header.Get("Content-Type"), "application/json") {
		t.Fatalf("GET /api/v1/nonexistent unexpected response: %d %q %q", resp.StatusCode, resp.Header.Get("Content-Type"), string(body))
	}
}
