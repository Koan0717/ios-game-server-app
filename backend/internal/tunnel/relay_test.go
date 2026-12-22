package tunnel

import (
	"encoding/base64"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func newTestRelayServer(t *testing.T) (*Relay, *httptest.Server) {
	t.Helper()
	mux := http.NewServeMux()
	relay := NewRelay("127.0.0.1", "0", "http", 0, 0)
	mux.HandleFunc("GET /api/v1/tunnel/register", relay.HandleRegisterWS)
	mux.HandleFunc("GET /api/v1/tunnels", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{"tunnels": relay.ListTunnels()})
	})
	mux.HandleFunc("GET /t/{tunnelId}/ws", relay.HandlePublicWS)
	mux.HandleFunc("GET /t/{tunnelId}/info", func(w http.ResponseWriter, r *http.Request) {
		relay.HandlePublicHTTP(w, r, "info")
	})
	mux.HandleFunc("GET /t/{tunnelId}/health", func(w http.ResponseWriter, r *http.Request) {
		relay.HandlePublicHTTP(w, r, "health")
	})
	ts := httptest.NewServer(mux)
	t.Cleanup(func() {
		relay.CloseAll()
		ts.Close()
	})
	return relay, ts
}

func TestRelayWebSocketAndHTTPProxy(t *testing.T) {
	relay, ts := newTestRelayServer(t)
	wsURL := "ws" + strings.TrimPrefix(ts.URL, "http") + "/api/v1/tunnel/register"

	agent, _, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err != nil {
		t.Fatalf("agent dial: %v", err)
	}
	defer agent.Close()

	if err := agent.WriteJSON(map[string]any{
		"type":       "register",
		"serverName": "Android LAN Room",
		"protocol":   "ws",
		"localPort":  19135,
		"roomCode":   "AB12CD",
		"enableTcp":  false,
	}); err != nil {
		t.Fatalf("agent register: %v", err)
	}

	var regResp struct {
		Type   string     `json:"type"`
		Tunnel TunnelInfo `json:"tunnel"`
	}
	if err := agent.ReadJSON(&regResp); err != nil {
		t.Fatalf("read registered: %v", err)
	}
	if regResp.Type != "registered" || !strings.HasPrefix(regResp.Tunnel.TunnelID, "tun_") {
		t.Fatalf("unexpected registered frame: %+v", regResp)
	}
	tunID := regResp.Tunnel.TunnelID

	// Agent pump handling http_req and ws_open/ws_data
	done := make(chan struct{})
	go func() {
		defer close(done)
		for {
			_, raw, err := agent.ReadMessage()
			if err != nil {
				return
			}
			var f controlFrame
			if err := json.Unmarshal(raw, &f); err != nil {
				continue
			}
			switch f.Type {
			case "http_req":
				_ = agent.WriteJSON(map[string]any{
					"type":        "http_res",
					"reqId":       f.ReqID,
					"status":      200,
					"contentType": "application/json",
					"body":        `{"roomCode":"AB12CD","path":"` + f.Path + `"}`,
				})
			case "ws_open":
				_ = agent.WriteJSON(map[string]any{
					"type":     "ws_data",
					"clientId": f.ClientID,
					"data":     `{"type":"welcome","player":"` + f.Player + `"}`,
				})
			case "ws_data":
				_ = agent.WriteJSON(map[string]any{
					"type":     "ws_data",
					"clientId": f.ClientID,
					"data":     "echo:" + f.Data,
				})
			}
		}
	}()

	// Verify list tunnels
	resp, err := http.Get(ts.URL + "/api/v1/tunnels")
	if err != nil {
		t.Fatalf("list tunnels: %v", err)
	}
	var listBody struct {
		Tunnels []TunnelInfo `json:"tunnels"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&listBody)
	resp.Body.Close()
	if len(listBody.Tunnels) != 1 || listBody.Tunnels[0].RoomCode != "AB12CD" {
		t.Fatalf("unexpected tunnels list: %+v", listBody)
	}

	// Verify public HTTP /info proxy
	resp, err = http.Get(ts.URL + "/t/" + tunID + "/info")
	if err != nil {
		t.Fatalf("public info: %v", err)
	}
	infoBytes, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || !strings.Contains(string(infoBytes), "AB12CD") {
		t.Fatalf("unexpected public info response: %d %s", resp.StatusCode, string(infoBytes))
	}

	// Verify public WS bidirectional relay
	extURL := "ws" + strings.TrimPrefix(ts.URL, "http") + "/t/" + tunID + "/ws?player=Guest1"
	guest, _, err := websocket.DefaultDialer.Dial(extURL, nil)
	if err != nil {
		t.Fatalf("guest ws dial: %v", err)
	}
	_, welcomeRaw, err := guest.ReadMessage()
	if err != nil || !strings.Contains(string(welcomeRaw), "Guest1") {
		t.Fatalf("expected welcome with Guest1, got %q err=%v", string(welcomeRaw), err)
	}
	if err := guest.WriteMessage(websocket.TextMessage, []byte("hello-world")); err != nil {
		t.Fatalf("guest write: %v", err)
	}
	_, echoRaw, err := guest.ReadMessage()
	if err != nil || string(echoRaw) != "echo:hello-world" {
		t.Fatalf("expected echo:hello-world, got %q err=%v", string(echoRaw), err)
	}
	_ = guest.Close()

	// Disconnect agent and verify tunnel cleanup
	_ = agent.Close()
	<-done
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if len(relay.ListTunnels()) == 0 {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatalf("expected tunnel cleanup after agent disconnect, remaining=%d", len(relay.ListTunnels()))
}

func TestRelayTCPForwarding(t *testing.T) {
	_, ts := newTestRelayServer(t)

	// Local TCP echo server standing in for Android's local MC Java server
	echoLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("echo listen: %v", err)
	}
	defer echoLn.Close()
	echoPort := echoLn.Addr().(*net.TCPAddr).Port

	go func() {
		for {
			c, err := echoLn.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = io.Copy(conn, conn)
			}(c)
		}
	}()

	wsURL := "ws" + strings.TrimPrefix(ts.URL, "http") + "/api/v1/tunnel/register"
	agent, _, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err != nil {
		t.Fatalf("agent dial: %v", err)
	}
	defer agent.Close()

	if err := agent.WriteJSON(map[string]any{
		"type":       "register",
		"serverName": "Android MC Java",
		"protocol":   "tcp",
		"localPort":  echoPort,
		"enableTcp":  true,
	}); err != nil {
		t.Fatalf("agent register: %v", err)
	}

	var regResp struct {
		Type   string     `json:"type"`
		Tunnel TunnelInfo `json:"tunnel"`
	}
	if err := agent.ReadJSON(&regResp); err != nil {
		t.Fatalf("read registered: %v", err)
	}
	if regResp.Tunnel.PublicTcpPort <= 0 || regResp.Tunnel.PublicTcpAddr == "" {
		t.Fatalf("expected public TCP listener allocated, got %+v", regResp.Tunnel)
	}

	// Agent bridges TCP streams to local echo server
	go func() {
		streams := make(map[string]net.Conn)
		defer func() {
			for _, c := range streams {
				_ = c.Close()
			}
		}()
		for {
			_, raw, err := agent.ReadMessage()
			if err != nil {
				return
			}
			var f controlFrame
			if err := json.Unmarshal(raw, &f); err != nil {
				continue
			}
			switch f.Type {
			case "tcp_open":
				lc, err := net.Dial("tcp", echoLn.Addr().String())
				if err != nil {
					continue
				}
				streams[f.StreamID] = lc
				go func(sid string, conn net.Conn) {
					buf := make([]byte, 4096)
					for {
						n, err := conn.Read(buf)
						if n > 0 {
							_ = agent.WriteJSON(map[string]any{
								"type":     "tcp_data",
								"streamId": sid,
								"data":     base64.StdEncoding.EncodeToString(buf[:n]),
							})
						}
						if err != nil {
							return
						}
					}
				}(f.StreamID, lc)
			case "tcp_data":
				if lc := streams[f.StreamID]; lc != nil {
					b, err := base64.StdEncoding.DecodeString(f.Data)
					if err == nil {
						_, _ = lc.Write(b)
					}
				}
			case "tcp_close":
				if lc := streams[f.StreamID]; lc != nil {
					_ = lc.Close()
					delete(streams, f.StreamID)
				}
			}
		}
	}()

	// External TCP player dials relay's public TCP address
	ext, err := net.DialTimeout("tcp", regResp.Tunnel.PublicTcpAddr, 3*time.Second)
	if err != nil {
		t.Fatalf("dial public tcp %s: %v", regResp.Tunnel.PublicTcpAddr, err)
	}
	defer ext.Close()
	_ = ext.SetDeadline(time.Now().Add(3 * time.Second))

	payload := "ping-minecraft-through-relay"
	if _, err := ext.Write([]byte(payload)); err != nil {
		t.Fatalf("ext write: %v", err)
	}
	buf := make([]byte, len(payload))
	if _, err := io.ReadFull(ext, buf); err != nil {
		t.Fatalf("ext read: %v", err)
	}
	if string(buf) != payload {
		t.Fatalf("expected %q, got %q", payload, string(buf))
	}
}
