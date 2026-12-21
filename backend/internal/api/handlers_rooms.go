package api

import (
	"net/http"
)

func (s *Server) handleGetRoom(w http.ResponseWriter, r *http.Request) {
	serverID := r.PathValue("serverId")
	srv, err := s.store.GetServer(serverID)
	if err != nil {
		writeError(w, http.StatusNotFound, "room server not found")
		return
	}
	if srv.TemplateID != "lan-room" {
		writeError(w, http.StatusBadRequest, "server is not a lan-room instance")
		return
	}
	state := s.mgr.Room().GetRoomState(&srv)
	writeJSON(w, http.StatusOK, state)
}

func (s *Server) handleRoomWS(w http.ResponseWriter, r *http.Request) {
	serverID := r.PathValue("serverId")
	srv, err := s.store.GetServer(serverID)
	if err != nil {
		writeError(w, http.StatusNotFound, "room server not found")
		return
	}
	if srv.TemplateID != "lan-room" {
		writeError(w, http.StatusBadRequest, "server is not a lan-room instance")
		return
	}

	conn, err := wsUpgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}

	player := r.URL.Query().Get("player")
	s.mgr.Room().ServeRoomWS(&srv, conn, player)
}
