package api

import (
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/koan0717/ios-game-server-app/backend/internal/auth"
	"github.com/koan0717/ios-game-server-app/backend/internal/cloudvps"
	"github.com/koan0717/ios-game-server-app/backend/internal/config"
	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/monitor"
	"github.com/koan0717/ios-game-server-app/backend/internal/runtime"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
	"github.com/koan0717/ios-game-server-app/backend/internal/tunnel"
)

// Server wires all HTTP and WebSocket routes for GameForge.
type Server struct {
	cfg         *config.Config
	store       *store.Store
	auth        *auth.Service
	mgr         *runtime.Manager
	monitor     *monitor.Monitor
	relay       *tunnel.Relay
	vpsProvider cloudvps.Provider
	mux         *http.ServeMux
	handler     http.Handler
}

// NewServer constructs an API Server and registers every route on Go 1.22+ ServeMux.
func NewServer(cfg *config.Config, st *store.Store, authSvc *auth.Service, mgr *runtime.Manager, mon *monitor.Monitor) *Server {
	s := &Server{
		cfg:         cfg,
		store:       st,
		auth:        authSvc,
		mgr:         mgr,
		monitor:     mon,
		relay:       tunnel.NewRelay(cfg.PublicHost, cfg.Port, cfg.PublicScheme, cfg.TunnelPortMin, cfg.TunnelPortMax),
		vpsProvider: cloudvps.NewProvider(cfg.VPSProvider, cfg.VPSAPIKey),
		mux:         http.NewServeMux(),
	}

	// Keep store synchronized when mock console runs `stop` or `whitelist` commands.
	mgr.Mock().SetCallbacks(
		func(serverID string) {
			_, _ = st.UpdateServer(serverID, func(srv *models.GameServer) {
				srv.Status = models.StatusStopped
				srv.CPUPercent = 0
				srv.MemoryUsedMb = 0
				srv.OnlinePlayers = 0
			})
			mon.BroadcastStatus(serverID, models.StatusStopped)
		},
		func(serverID string, enabled bool, list []string) {
			_, _ = st.UpdateServer(serverID, func(srv *models.GameServer) {
				srv.Config.WhitelistEnabled = enabled
				srv.Config.Whitelist = append([]string{}, list...)
			})
		},
	)

	s.registerRoutes()
	s.handler = corsMiddleware(s.mux)
	return s
}

// Close releases active reverse tunnel listeners and bridged connections.
func (s *Server) Close() {
	if s.relay != nil {
		s.relay.CloseAll()
	}
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.handler.ServeHTTP(w, r)
}

func (s *Server) registerRoutes() {
	// Health & Auth
	s.mux.HandleFunc("GET /api/v1/health", s.handleHealth)
	s.mux.HandleFunc("POST /api/v1/auth/register", s.handleRegister)
	s.mux.HandleFunc("POST /api/v1/auth/login", s.handleLogin)
	s.mux.HandleFunc("GET /api/v1/auth/me", s.auth.Middleware(s.handleMe))

	// Hosts (Authenticated)
	s.mux.HandleFunc("GET /api/v1/hosts", s.auth.Middleware(s.handleListHosts))
	s.mux.HandleFunc("POST /api/v1/hosts", s.auth.Middleware(s.handleCreateHost))
	s.mux.HandleFunc("PUT /api/v1/hosts/{id}", s.auth.Middleware(s.handleUpdateHost))
	s.mux.HandleFunc("DELETE /api/v1/hosts/{id}", s.auth.Middleware(s.handleDeleteHost))
	s.mux.HandleFunc("POST /api/v1/hosts/{id}/ping", s.auth.Middleware(s.handlePingHost))
	s.mux.HandleFunc("GET /api/v1/host/system", s.auth.Middleware(s.handleHostSystemInfo))

	// Templates (Public)
	s.mux.HandleFunc("GET /api/v1/templates", s.handleListTemplates)

	// Game Servers (Authenticated)
	s.mux.HandleFunc("GET /api/v1/servers", s.auth.Middleware(s.handleListServers))
	s.mux.HandleFunc("POST /api/v1/servers", s.auth.Middleware(s.handleCreateServer))
	s.mux.HandleFunc("GET /api/v1/servers/{id}", s.auth.Middleware(s.handleGetServer))
	s.mux.HandleFunc("DELETE /api/v1/servers/{id}", s.auth.Middleware(s.handleDeleteServer))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/start", s.auth.Middleware(s.handleStartServer))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/stop", s.auth.Middleware(s.handleStopServer))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/restart", s.auth.Middleware(s.handleRestartServer))
	s.mux.HandleFunc("GET /api/v1/servers/{id}/metrics", s.auth.Middleware(s.handleGetMetrics))
	s.mux.HandleFunc("GET /api/v1/servers/{id}/logs", s.auth.Middleware(s.handleGetLogs))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/command", s.auth.Middleware(s.handleSendCommand))
	s.mux.HandleFunc("GET /api/v1/servers/{id}/console", s.auth.Middleware(s.handleConsoleWS))
	s.mux.HandleFunc("GET /api/v1/servers/{id}/config", s.auth.Middleware(s.handleGetConfig))
	s.mux.HandleFunc("PUT /api/v1/servers/{id}/config", s.auth.Middleware(s.handleUpdateConfig))
	s.mux.HandleFunc("GET /api/v1/servers/{id}/backups", s.auth.Middleware(s.handleListBackups))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/backups", s.auth.Middleware(s.handleCreateBackup))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/backups/{backupId}/restore", s.auth.Middleware(s.handleRestoreBackup))
	s.mux.HandleFunc("DELETE /api/v1/servers/{id}/backups/{backupId}", s.auth.Middleware(s.handleDeleteBackup))

	// Server Internal Content: Worlds, Java MODs/ResourcePacks/DataPacks, Bedrock BP/RP
	s.mux.HandleFunc("GET /api/v1/servers/{id}/worlds", s.auth.Middleware(s.handleListWorlds))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/worlds", s.auth.Middleware(s.handleCreateWorld))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/worlds/import", s.auth.Middleware(s.handleImportWorld))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/worlds/{worldName}/activate", s.auth.Middleware(s.handleActivateWorld))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/worlds/{worldName}/backup", s.auth.Middleware(s.handleBackupWorld))
	s.mux.HandleFunc("DELETE /api/v1/servers/{id}/worlds/{worldName}", s.auth.Middleware(s.handleDeleteWorld))
	s.mux.HandleFunc("GET /api/v1/servers/{id}/content", s.auth.Middleware(s.handleListContent))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/content/upload", s.auth.Middleware(s.handleUploadContent))
	s.mux.HandleFunc("POST /api/v1/servers/{id}/content/{itemId}/toggle", s.auth.Middleware(s.handleToggleContent))
	s.mux.HandleFunc("DELETE /api/v1/servers/{id}/content/{itemId}", s.auth.Middleware(s.handleDeleteContent))

	// Cloud VPS Brokerage (Method A: 1-to-1 dedicated VPS per contract).
	// Unreleased paid feature: routes exist only when CLOUD_VPS_ENABLED=true.
	if s.cfg.CloudVPSEnabled {
		s.mux.HandleFunc("GET /api/v1/cloud-vps/catalog", s.auth.Middleware(s.handleGetCloudVpsCatalog))
		s.mux.HandleFunc("GET /api/v1/cloud-vps/instances", s.auth.Middleware(s.handleListCloudVpsInstances))
		s.mux.HandleFunc("POST /api/v1/cloud-vps/orders", s.auth.Middleware(s.handleCreateCloudVpsOrder))
		s.mux.HandleFunc("POST /api/v1/cloud-vps/instances/{id}/power", s.auth.Middleware(s.handlePowerCloudVpsInstance))
		s.mux.HandleFunc("DELETE /api/v1/cloud-vps/instances/{id}", s.auth.Middleware(s.handleDeleteCloudVpsInstance))
		s.mux.HandleFunc("POST /api/v1/cloud-vps/webhooks/stripe", s.handleCloudVpsStripeWebhook)
	}

	// LAN Multiplayer Rooms (accessible to authenticated users and guest participants)
	s.mux.HandleFunc("GET /api/v1/rooms/{serverId}", s.handleGetRoom)
	s.mux.HandleFunc("GET /api/v1/rooms/{serverId}/ws", s.handleRoomWS)

	// Reverse Tunnel Relay (expose Android/LAN servers over internet without port forwarding)
	s.mux.HandleFunc("GET /api/v1/tunnel/register", s.handleTunnelRegister)
	s.mux.HandleFunc("GET /api/v1/tunnels", s.handleListTunnels)
	s.mux.HandleFunc("GET /t/{tunnelId}/ws", s.handleTunnelPublicWS)
	s.mux.HandleFunc("GET /t/{tunnelId}/info", s.handleTunnelPublicInfo)
	s.mux.HandleFunc("GET /t/{tunnelId}/health", s.handleTunnelPublicHealth)

	// Optional static web UI serving (e.g. built Flutter Web bundle for single-origin hosting)
	if s.cfg.WebDir != "" {
		s.mux.Handle("GET /", spaFileHandler(s.cfg.WebDir))
	}
}

func spaFileHandler(webDir string) http.Handler {
	absRoot, err := filepath.Abs(webDir)
	if err != nil {
		absRoot = filepath.Clean(webDir)
	}
	indexPath := filepath.Join(absRoot, "index.html")
	prefix := absRoot + string(os.PathSeparator)

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/api/") || r.URL.Path == "/api" {
			writeError(w, http.StatusNotFound, "not found")
			return
		}

		rel := strings.TrimPrefix(filepath.Clean("/"+r.URL.Path), "/")
		candidate := filepath.Join(absRoot, rel)
		if candidate != absRoot && !strings.HasPrefix(candidate, prefix) {
			writeError(w, http.StatusBadRequest, "invalid path")
			return
		}

		if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
			http.ServeFile(w, r, candidate)
			return
		}
		http.ServeFile(w, r, indexPath)
	})
}
