package tunnel

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/gorilla/websocket"
)

var wsUpgrader = websocket.Upgrader{
	ReadBufferSize:  4096,
	WriteBufferSize: 4096,
	CheckOrigin:     func(_ *http.Request) bool { return true },
}

// TunnelInfo is the public camelCase metadata for an active reverse tunnel.
type TunnelInfo struct {
	TunnelID         string    `json:"tunnelId"`
	ServerName       string    `json:"serverName"`
	Protocol         string    `json:"protocol"`
	LocalPort        int       `json:"localPort"`
	RoomCode         string    `json:"roomCode"`
	PublicWsUrl      string    `json:"publicWsUrl"`
	PublicHttpUrl    string    `json:"publicHttpUrl"`
	PublicTcpAddr    string    `json:"publicTcpAddr"`
	PublicTcpPort    int       `json:"publicTcpPort"`
	ConnectedClients int       `json:"connectedClients"`
	BytesIn          int64     `json:"bytesIn"`
	BytesOut         int64     `json:"bytesOut"`
	CreatedAt        time.Time `json:"createdAt"`
}

type registerFrame struct {
	Type       string `json:"type"`
	ServerName string `json:"serverName"`
	Protocol   string `json:"protocol"`
	LocalPort  int    `json:"localPort"`
	RoomCode   string `json:"roomCode"`
	EnableTcp  bool   `json:"enableTcp"`
}

type controlFrame struct {
	Type     string `json:"type"`
	ReqID    string `json:"reqId,omitempty"`
	ClientID string `json:"clientId,omitempty"`
	StreamID string `json:"streamId,omitempty"`
	Data     string `json:"data,omitempty"`
	Status   int    `json:"status,omitempty"`
	Body     string `json:"body,omitempty"`
	CType    string `json:"contentType,omitempty"`
	Method   string `json:"method,omitempty"`
	Path     string `json:"path,omitempty"`
	Player   string `json:"player,omitempty"`
	Remote   string `json:"remoteAddr,omitempty"`
}

type httpProxyResponse struct {
	Status      int
	ContentType string
	Body        string
}

type activeTunnel struct {
	info      TunnelInfo
	agentConn *websocket.Conn
	writeMu   sync.Mutex

	tcpListener net.Listener

	mu           sync.Mutex
	closed       bool
	wsClients    map[string]*websocket.Conn
	tcpStreams   map[string]net.Conn
	pendingHTTP  map[string]chan httpProxyResponse
	bytesIn      atomic.Int64
	bytesOut     atomic.Int64
	clientCount  atomic.Int64
	wsWriteLocks map[string]*sync.Mutex
}

func (t *activeTunnel) sendJSON(v any) error {
	t.writeMu.Lock()
	defer t.writeMu.Unlock()
	_ = t.agentConn.SetWriteDeadline(time.Now().Add(10 * time.Second))
	return t.agentConn.WriteJSON(v)
}

func (t *activeTunnel) snapshot() TunnelInfo {
	info := t.info
	info.ConnectedClients = int(t.clientCount.Load())
	info.BytesIn = t.bytesIn.Load()
	info.BytesOut = t.bytesOut.Load()
	return info
}

func (t *activeTunnel) closeAll() {
	t.mu.Lock()
	if t.closed {
		t.mu.Unlock()
		return
	}
	t.closed = true
	ln := t.tcpListener
	t.tcpListener = nil
	wsMap := t.wsClients
	t.wsClients = make(map[string]*websocket.Conn)
	t.wsWriteLocks = make(map[string]*sync.Mutex)
	tcpMap := t.tcpStreams
	t.tcpStreams = make(map[string]net.Conn)
	httpMap := t.pendingHTTP
	t.pendingHTTP = make(map[string]chan httpProxyResponse)
	t.mu.Unlock()

	if ln != nil {
		_ = ln.Close()
	}
	for _, c := range wsMap {
		_ = c.Close()
	}
	for _, c := range tcpMap {
		_ = c.Close()
	}
	for _, ch := range httpMap {
		close(ch)
	}
	_ = t.agentConn.Close()
}

// Relay accepts outbound WebSocket tunnel registrations from Android devices or PCs
// and exposes HTTP, WebSocket, and optional TCP endpoints for external players.
type Relay struct {
	publicHost   string
	publicPort   string
	publicScheme string
	portMin      int
	portMax      int

	mu      sync.RWMutex
	tunnels map[string]*activeTunnel
}

// NewRelay constructs a Relay instance using server configuration.
func NewRelay(publicHost, publicPort, publicScheme string, portMin, portMax int) *Relay {
	scheme := strings.ToLower(strings.TrimSpace(publicScheme))
	if scheme != "https" {
		scheme = "http"
	}
	host := strings.TrimSpace(publicHost)
	if host == "" {
		host = "127.0.0.1"
	}
	port := strings.TrimSpace(publicPort)
	if port == "" {
		port = "8080"
	}
	return &Relay{
		publicHost:   host,
		publicPort:   port,
		publicScheme: scheme,
		portMin:      portMin,
		portMax:      portMax,
		tunnels:      make(map[string]*activeTunnel),
	}
}

func randomHex(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (r *Relay) hostPortLabel() string {
	if (r.publicScheme == "http" && r.publicPort == "80") ||
		(r.publicScheme == "https" && r.publicPort == "443") {
		return r.publicHost
	}
	return net.JoinHostPort(r.publicHost, r.publicPort)
}

func (r *Relay) wsScheme() string {
	if r.publicScheme == "https" {
		return "wss"
	}
	return "ws"
}

func (r *Relay) listenTCP() (net.Listener, int, error) {
	if r.portMin > 0 && r.portMax >= r.portMin {
		for p := r.portMin; p <= r.portMax; p++ {
			ln, err := net.Listen("tcp", fmt.Sprintf(":%d", p))
			if err == nil {
				return ln, p, nil
			}
		}
		return nil, 0, fmt.Errorf("no free TCP port available in range %d-%d", r.portMin, r.portMax)
	}
	ln, err := net.Listen("tcp", ":0")
	if err != nil {
		return nil, 0, err
	}
	tcpAddr, ok := ln.Addr().(*net.TCPAddr)
	if !ok {
		_ = ln.Close()
		return nil, 0, errors.New("unexpected listener address type")
	}
	return ln, tcpAddr.Port, nil
}

// ListTunnels returns snapshots of all currently active tunnels.
func (r *Relay) ListTunnels() []TunnelInfo {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]TunnelInfo, 0, len(r.tunnels))
	for _, t := range r.tunnels {
		out = append(out, t.snapshot())
	}
	return out
}

// CloseAll terminates every active tunnel and its listeners/clients.
func (r *Relay) CloseAll() {
	r.mu.Lock()
	all := make([]*activeTunnel, 0, len(r.tunnels))
	for id, t := range r.tunnels {
		all = append(all, t)
		delete(r.tunnels, id)
	}
	r.mu.Unlock()

	for _, t := range all {
		t.closeAll()
	}
}

// HandleRegisterWS upgrades an outbound agent WebSocket connection and registers a tunnel.
func (r *Relay) HandleRegisterWS(w http.ResponseWriter, req *http.Request) {
	conn, err := wsUpgrader.Upgrade(w, req, nil)
	if err != nil {
		return
	}
	defer conn.Close()

	_ = conn.SetReadDeadline(time.Now().Add(15 * time.Second))
	var reg registerFrame
	if err := conn.ReadJSON(&reg); err != nil || strings.ToLower(reg.Type) != "register" {
		_ = conn.WriteJSON(map[string]any{
			"type":  "error",
			"error": "expected initial register frame",
		})
		return
	}
	_ = conn.SetReadDeadline(time.Time{})

	proto := strings.ToLower(strings.TrimSpace(reg.Protocol))
	if proto == "" {
		proto = "ws"
	}
	serverName := strings.TrimSpace(reg.ServerName)
	if serverName == "" {
		serverName = "GameForge Server"
	}
	if reg.LocalPort <= 0 || reg.LocalPort > 65535 {
		_ = conn.WriteJSON(map[string]any{
			"type":  "error",
			"error": "invalid localPort",
		})
		return
	}

	tunnelID := "tun_" + randomHex(4)
	base := r.hostPortLabel()
	info := TunnelInfo{
		TunnelID:      tunnelID,
		ServerName:    serverName,
		Protocol:      proto,
		LocalPort:     reg.LocalPort,
		RoomCode:      strings.TrimSpace(reg.RoomCode),
		PublicWsUrl:   fmt.Sprintf("%s://%s/t/%s/ws", r.wsScheme(), base, tunnelID),
		PublicHttpUrl: fmt.Sprintf("%s://%s/t/%s/info", r.publicScheme, base, tunnelID),
		CreatedAt:     time.Now().UTC(),
	}

	wantTCP := reg.EnableTcp || proto == "tcp" || proto == "mc-java"
	var tcpLn net.Listener
	if wantTCP {
		ln, tcpPort, err := r.listenTCP()
		if err != nil {
			_ = conn.WriteJSON(map[string]any{
				"type":  "error",
				"error": fmt.Sprintf("open public TCP port: %v", err),
			})
			return
		}
		tcpLn = ln
		info.PublicTcpPort = tcpPort
		info.PublicTcpAddr = net.JoinHostPort(r.publicHost, fmt.Sprintf("%d", tcpPort))
	}

	tun := &activeTunnel{
		info:         info,
		agentConn:    conn,
		tcpListener:  tcpLn,
		wsClients:    make(map[string]*websocket.Conn),
		wsWriteLocks: make(map[string]*sync.Mutex),
		tcpStreams:   make(map[string]net.Conn),
		pendingHTTP:  make(map[string]chan httpProxyResponse),
	}

	r.mu.Lock()
	r.tunnels[tunnelID] = tun
	r.mu.Unlock()

	defer func() {
		r.mu.Lock()
		delete(r.tunnels, tunnelID)
		r.mu.Unlock()
		tun.closeAll()
	}()

	if err := tun.sendJSON(map[string]any{
		"type":   "registered",
		"tunnel": tun.snapshot(),
	}); err != nil {
		return
	}

	if tcpLn != nil {
		go r.acceptTCPLoop(tun, tcpLn)
	}

	// Read frames from agent until disconnect.
	for {
		_, raw, err := conn.ReadMessage()
		if err != nil {
			return
		}
		var frame controlFrame
		if err := json.Unmarshal(raw, &frame); err != nil {
			continue
		}
		switch strings.ToLower(frame.Type) {
		case "ping":
			_ = tun.sendJSON(map[string]string{"type": "pong"})
		case "http_res":
			tun.mu.Lock()
			ch, ok := tun.pendingHTTP[frame.ReqID]
			if ok {
				delete(tun.pendingHTTP, frame.ReqID)
			}
			tun.mu.Unlock()
			if ok {
				status := frame.Status
				if status == 0 {
					status = http.StatusOK
				}
				ctype := frame.CType
				if ctype == "" {
					ctype = "application/json; charset=utf-8"
				}
				ch <- httpProxyResponse{
					Status:      status,
					ContentType: ctype,
					Body:        frame.Body,
				}
				close(ch)
			}
		case "ws_data":
			tun.mu.Lock()
			clientConn := tun.wsClients[frame.ClientID]
			wmu := tun.wsWriteLocks[frame.ClientID]
			tun.mu.Unlock()
			if clientConn != nil && wmu != nil {
				data := []byte(frame.Data)
				tun.bytesOut.Add(int64(len(data)))
				wmu.Lock()
				_ = clientConn.SetWriteDeadline(time.Now().Add(5 * time.Second))
				_ = clientConn.WriteMessage(websocket.TextMessage, data)
				wmu.Unlock()
			}
		case "ws_close":
			tun.mu.Lock()
			clientConn := tun.wsClients[frame.ClientID]
			delete(tun.wsClients, frame.ClientID)
			delete(tun.wsWriteLocks, frame.ClientID)
			tun.mu.Unlock()
			if clientConn != nil {
				_ = clientConn.Close()
			}
		case "tcp_data":
			if frame.Data == "" {
				continue
			}
			decoded, err := base64.StdEncoding.DecodeString(frame.Data)
			if err != nil {
				continue
			}
			tun.mu.Lock()
			tc := tun.tcpStreams[frame.StreamID]
			tun.mu.Unlock()
			if tc != nil {
				tun.bytesOut.Add(int64(len(decoded)))
				_ = tc.SetWriteDeadline(time.Now().Add(5 * time.Second))
				if _, err := tc.Write(decoded); err != nil {
					_ = tc.Close()
				}
			}
		case "tcp_close":
			tun.mu.Lock()
			tc := tun.tcpStreams[frame.StreamID]
			delete(tun.tcpStreams, frame.StreamID)
			tun.mu.Unlock()
			if tc != nil {
				_ = tc.Close()
			}
		}
	}
}

func (r *Relay) acceptTCPLoop(tun *activeTunnel, ln net.Listener) {
	for {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		streamID := "tcp_" + randomHex(4)
		tun.mu.Lock()
		if tun.closed {
			tun.mu.Unlock()
			_ = conn.Close()
			return
		}
		tun.tcpStreams[streamID] = conn
		tun.mu.Unlock()
		tun.clientCount.Add(1)

		go r.pumpTCPConn(tun, streamID, conn)
	}
}

func (r *Relay) pumpTCPConn(tun *activeTunnel, streamID string, conn net.Conn) {
	defer func() {
		tun.mu.Lock()
		delete(tun.tcpStreams, streamID)
		closed := tun.closed
		tun.mu.Unlock()
		tun.clientCount.Add(-1)
		_ = conn.Close()
		if !closed {
			_ = tun.sendJSON(controlFrame{Type: "tcp_close", StreamID: streamID})
		}
	}()

	if err := tun.sendJSON(controlFrame{
		Type:     "tcp_open",
		StreamID: streamID,
		Remote:   conn.RemoteAddr().String(),
	}); err != nil {
		return
	}

	buf := make([]byte, 16*1024)
	for {
		n, err := conn.Read(buf)
		if n > 0 {
			tun.bytesIn.Add(int64(n))
			encoded := base64.StdEncoding.EncodeToString(buf[:n])
			if sendErr := tun.sendJSON(controlFrame{
				Type:     "tcp_data",
				StreamID: streamID,
				Data:     encoded,
			}); sendErr != nil {
				return
			}
		}
		if err != nil {
			if !errors.Is(err, io.EOF) {
				return
			}
			return
		}
	}
}

func (r *Relay) getTunnel(id string) *activeTunnel {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.tunnels[id]
}

// HandlePublicHTTP proxies a public HTTP GET request (e.g. /info or /health) to the tunnel agent.
func (r *Relay) HandlePublicHTTP(w http.ResponseWriter, req *http.Request, subpath string) {
	tunnelID := req.PathValue("tunnelId")
	tun := r.getTunnel(tunnelID)
	if tun == nil {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(http.StatusNotFound)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": "tunnel not found"})
		return
	}

	reqID := "req_" + randomHex(4)
	ch := make(chan httpProxyResponse, 1)

	tun.mu.Lock()
	if tun.closed {
		tun.mu.Unlock()
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(http.StatusBadGateway)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": "tunnel closed"})
		return
	}
	tun.pendingHTTP[reqID] = ch
	tun.mu.Unlock()

	cleanPath := "/" + strings.TrimPrefix(subpath, "/")
	if err := tun.sendJSON(controlFrame{
		Type:   "http_req",
		ReqID:  reqID,
		Method: req.Method,
		Path:   cleanPath,
	}); err != nil {
		tun.mu.Lock()
		delete(tun.pendingHTTP, reqID)
		tun.mu.Unlock()
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(http.StatusBadGateway)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": "tunnel send failed"})
		return
	}

	select {
	case res, ok := <-ch:
		if !ok {
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.WriteHeader(http.StatusBadGateway)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": "tunnel closed"})
			return
		}
		tun.bytesOut.Add(int64(len(res.Body)))
		w.Header().Set("Content-Type", res.ContentType)
		w.WriteHeader(res.Status)
		_, _ = io.WriteString(w, res.Body)
	case <-time.After(5 * time.Second):
		tun.mu.Lock()
		delete(tun.pendingHTTP, reqID)
		tun.mu.Unlock()
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(http.StatusGatewayTimeout)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": "tunnel request timed out"})
	case <-req.Context().Done():
		tun.mu.Lock()
		delete(tun.pendingHTTP, reqID)
		tun.mu.Unlock()
	}
}

// HandlePublicWS upgrades an external WebSocket player client and bridges frames through the tunnel agent.
func (r *Relay) HandlePublicWS(w http.ResponseWriter, req *http.Request) {
	tunnelID := req.PathValue("tunnelId")
	tun := r.getTunnel(tunnelID)
	if tun == nil {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(http.StatusNotFound)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": "tunnel not found"})
		return
	}

	clientConn, err := wsUpgrader.Upgrade(w, req, nil)
	if err != nil {
		return
	}
	clientID := "wsc_" + randomHex(4)
	wmu := &sync.Mutex{}

	tun.mu.Lock()
	if tun.closed {
		tun.mu.Unlock()
		_ = clientConn.Close()
		return
	}
	tun.wsClients[clientID] = clientConn
	tun.wsWriteLocks[clientID] = wmu
	tun.mu.Unlock()
	tun.clientCount.Add(1)

	defer func() {
		tun.mu.Lock()
		delete(tun.wsClients, clientID)
		delete(tun.wsWriteLocks, clientID)
		closed := tun.closed
		tun.mu.Unlock()
		tun.clientCount.Add(-1)
		_ = clientConn.Close()
		if !closed {
			_ = tun.sendJSON(controlFrame{Type: "ws_close", ClientID: clientID})
		}
	}()

	if err := tun.sendJSON(controlFrame{
		Type:     "ws_open",
		ClientID: clientID,
		Player:   req.URL.Query().Get("player"),
	}); err != nil {
		return
	}

	for {
		_, data, err := clientConn.ReadMessage()
		if err != nil {
			return
		}
		tun.bytesIn.Add(int64(len(data)))
		if err := tun.sendJSON(controlFrame{
			Type:     "ws_data",
			ClientID: clientID,
			Data:     string(data),
		}); err != nil {
			return
		}
	}
}
