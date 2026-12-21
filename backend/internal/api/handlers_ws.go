package api

import (
	"context"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

var wsUpgrader = websocket.Upgrader{
	ReadBufferSize:  1024,
	WriteBufferSize: 1024,
	CheckOrigin:     func(_ *http.Request) bool { return true },
}

func (s *Server) handleConsoleWS(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}

	conn, err := wsUpgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer conn.Close()

	var writeMu sync.Mutex
	sendEvent := func(ev models.ConsoleEvent) bool {
		writeMu.Lock()
		defer writeMu.Unlock()
		_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
		return conn.WriteJSON(ev) == nil
	}

	rt := s.mgr.ForServer(&srv)

	// Send initial snapshot: status, recent logs, and latest metrics.
	if !sendEvent(models.ConsoleEvent{Type: "status", Status: srv.Status}) {
		return
	}
	if logs, err := rt.GetLogs(r.Context(), &srv, 50); err == nil {
		for i := range logs {
			entry := logs[i]
			if !sendEvent(models.ConsoleEvent{Type: "log", Entry: &entry}) {
				return
			}
		}
	}
	cur, _, players := s.monitor.GetSnapshot(id, srv.MemoryLimitMb)
	if !sendEvent(models.ConsoleEvent{Type: "metrics", Data: &cur, Players: players}) {
		return
	}

	logCh, unsubLogs := rt.SubscribeLogs(id)
	defer unsubLogs()
	monCh, unsubMon := s.monitor.Subscribe(id)
	defer unsubMon()

	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()

	go func() {
		defer func() {
			cancel()
			_ = conn.Close()
		}()
		for {
			select {
			case <-ctx.Done():
				return
			case entry := <-logCh:
				e := entry
				if !sendEvent(models.ConsoleEvent{Type: "log", Entry: &e}) {
					return
				}
			case ev := <-monCh:
				if !sendEvent(ev) {
					return
				}
			}
		}
	}()

	for {
		var msg struct {
			Type    string `json:"type"`
			Command string `json:"command"`
		}
		if err := conn.ReadJSON(&msg); err != nil {
			return
		}
		if strings.EqualFold(msg.Type, "command") && strings.TrimSpace(msg.Command) != "" {
			latestSrv, err := s.store.GetServer(id)
			if err != nil {
				continue
			}
			_, err = s.mgr.ForServer(&latestSrv).SendCommand(ctx, &latestSrv, msg.Command)
			if err != nil {
				errEntry := models.ConsoleLogEntry{
					ID:        "err",
					Timestamp: time.Now().UTC(),
					Level:     models.LogError,
					Message:   err.Error(),
				}
				_ = sendEvent(models.ConsoleEvent{Type: "log", Entry: &errEntry})
			}
		}
	}
}
