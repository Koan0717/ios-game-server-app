package api

import (
	"net/http"

	"github.com/koan0717/ios-game-server-app/backend/internal/tunnel"
)

func (s *Server) handleTunnelRegister(w http.ResponseWriter, r *http.Request) {
	s.relay.HandleRegisterWS(w, r)
}

func (s *Server) handleListTunnels(w http.ResponseWriter, _ *http.Request) {
	tunnels := s.relay.ListTunnels()
	if tunnels == nil {
		tunnels = []tunnel.TunnelInfo{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"tunnels": tunnels})
}

func (s *Server) handleTunnelPublicWS(w http.ResponseWriter, r *http.Request) {
	s.relay.HandlePublicWS(w, r)
}

func (s *Server) handleTunnelPublicInfo(w http.ResponseWriter, r *http.Request) {
	s.relay.HandlePublicHTTP(w, r, "info")
}

func (s *Server) handleTunnelPublicHealth(w http.ResponseWriter, r *http.Request) {
	s.relay.HandlePublicHTTP(w, r, "health")
}
