package api

import (
	"errors"
	"fmt"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/runtime"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
	"github.com/koan0717/ios-game-server-app/backend/internal/templates"
)

func (s *Server) handleListServers(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	servers := s.store.ListServers(q.Get("hostId"), q.Get("status"), q.Get("templateId"))
	writeJSON(w, http.StatusOK, map[string]any{"servers": servers})
}

func (s *Server) handleCreateServer(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name           string                 `json:"name"`
		TemplateID     string                 `json:"templateId"`
		HostID         string                 `json:"hostId"`
		Port           int                    `json:"port"`
		MaxPlayers     int                    `json:"maxPlayers"`
		MemoryLimitMb  int                    `json:"memoryLimitMb"`
		CPULimitCores  float64                `json:"cpuLimitCores"`
		DockerImage    string                 `json:"dockerImage"`
		DockerTag      string                 `json:"dockerTag"`
		Protocol       string                 `json:"protocol"`
		EnvVars        map[string]string      `json:"envVars"`
		Properties     map[string]string      `json:"properties"`
		VolumeMounts   []string               `json:"volumeMounts"`
		StartupCommand string                 `json:"startupCommand"`
		AutoSleep      *models.AutoSleepConfig `json:"autoSleep"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}

	if err := validateNumericProperties(req.Properties); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}

	req.Name = strings.TrimSpace(req.Name)
	req.TemplateID = strings.TrimSpace(req.TemplateID)
	if req.Name == "" {
		writeError(w, http.StatusBadRequest, "name is required")
		return
	}
	tpl, ok := templates.Find(req.TemplateID)
	if !ok {
		writeError(w, http.StatusBadRequest, "unknown templateId: "+req.TemplateID)
		return
	}

	hostID := strings.TrimSpace(req.HostID)
	if hostID == "" {
		hostID = store.LocalHostID
	}
	if _, err := s.store.GetHost(hostID); err != nil {
		writeError(w, http.StatusBadRequest, "unknown hostId: "+hostID)
		return
	}

	image := strings.TrimSpace(req.DockerImage)
	if image == "" {
		image = tpl.DockerImage
	}
	if tpl.ID == "custom-docker" && image == "" {
		writeError(w, http.StatusBadRequest, "dockerImage is required for custom-docker template")
		return
	}
	tag := strings.TrimSpace(req.DockerTag)
	if tag == "" {
		tag = tpl.DefaultTag
	}
	port := req.Port
	if port <= 0 {
		port = tpl.DefaultPort
	}
	protocol := strings.ToLower(strings.TrimSpace(req.Protocol))
	if protocol == "" {
		protocol = tpl.Protocol
	}
	maxPlayers := req.MaxPlayers
	if maxPlayers <= 0 {
		maxPlayers = tpl.DefaultMaxPlayers
	}
	memLimit := req.MemoryLimitMb
	if memLimit <= 0 {
		memLimit = tpl.RecommendedMemoryMb
	}
	cpuLimit := req.CPULimitCores
	if cpuLimit <= 0 {
		cpuLimit = 2.0
	}

	env := tpl.DefaultEnv
	for k, v := range req.EnvVars {
		env[k] = v
	}
	if tpl.ID == "minecraft-java" {
		if jv := strings.TrimSpace(env["JAVA_VERSION"]); jv == "8" || jv == "11" || jv == "17" || jv == "21" {
			reqTag := strings.TrimSpace(req.DockerTag)
			if reqTag == "" || reqTag == "latest" {
				tag = "java" + jv
			}
		}
		if strings.TrimSpace(env["MEMORY"]) == "" && memLimit > 0 {
			env["MEMORY"] = fmt.Sprintf("%dM", memLimit)
		}
		if minMb := strings.TrimSpace(env["MEMORY_MIN_MB"]); minMb != "" && strings.TrimSpace(env["INIT_MEMORY"]) == "" {
			env["INIT_MEMORY"] = minMb + "M"
		}
		if loaderVer := strings.TrimSpace(env["MOD_LOADER_VERSION"]); loaderVer != "" {
			switch strings.ToUpper(strings.TrimSpace(env["TYPE"])) {
			case "FORGE":
				env["FORGE_VERSION"] = loaderVer
			case "NEOFORGE":
				env["NEOFORGE_VERSION"] = loaderVer
			case "FABRIC":
				env["FABRIC_LOADER_VERSION"] = loaderVer
			}
		}
	}
	props := tpl.DefaultProperties
	for k, v := range req.Properties {
		props[k] = v
	}
	volumes := req.VolumeMounts
	if volumes == nil {
		volumes = []string{}
	}
	autoSleep := models.DefaultAutoSleep()
	if req.AutoSleep != nil {
		autoSleep = *req.AutoSleep
	}

	serverID := "srv_" + uuid.NewString()[:8]
	rtType := s.mgr.ContainerMode()
	connectAddr := fmt.Sprintf("%s:%d", s.cfg.PublicHost, port)
	if tpl.ID == "lan-room" {
		rtType = models.RuntimeRoom
		connectAddr = fmt.Sprintf("ws://%s:%s/api/v1/rooms/%s/ws", s.cfg.PublicHost, s.cfg.Port, serverID)
	}

	now := time.Now().UTC()
	srv, err := s.store.CreateServer(models.GameServer{
		ID:             serverID,
		Name:           req.Name,
		TemplateID:     tpl.ID,
		TemplateName:   tpl.Name,
		Category:       tpl.Category,
		HostID:         hostID,
		Status:         models.StatusStopped,
		RuntimeType:    rtType,
		ConnectAddress: connectAddr,
		Port:           port,
		Protocol:       protocol,
		DockerImage:    image,
		DockerTag:      tag,
		MaxPlayers:     maxPlayers,
		MemoryLimitMb:  memLimit,
		CPULimitCores:  cpuLimit,
		Config: models.ServerConfig{
			Properties:       props,
			EnvVars:          env,
			VolumeMounts:     volumes,
			StartupCommand:   strings.TrimSpace(req.StartupCommand),
			WhitelistEnabled: false,
			Whitelist:        []string{},
			AutoSleep:        autoSleep,
		},
		LastActivityAt: now,
		CreatedAt:      now,
		UpdatedAt:      now,
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to save server")
		return
	}

	writeJSON(w, http.StatusCreated, map[string]any{"server": srv})
}

func (s *Server) handleGetServer(w http.ResponseWriter, r *http.Request) {
	srv, err := s.store.GetServer(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"server": srv})
}

func (s *Server) handleDeleteServer(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	rt := s.mgr.ForServer(&srv)
	_ = rt.Remove(r.Context(), &srv)
	s.monitor.RemoveServer(id)
	if err := s.store.DeleteServer(id); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to delete server")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) handleStartServer(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	rt := s.mgr.ForServer(&srv)
	cid, err := rt.Start(r.Context(), &srv)
	if err != nil {
		_, _ = s.store.UpdateServer(id, func(cur *models.GameServer) {
			cur.Status = models.StatusError
		})
		s.monitor.BroadcastStatus(id, models.StatusError)
		writeError(w, http.StatusInternalServerError, "failed to start server: "+err.Error())
		return
	}

	now := time.Now().UTC()
	updated, err := s.store.UpdateServer(id, func(cur *models.GameServer) {
		cur.Status = models.StatusRunning
		cur.ContainerID = cid
		cur.LastActivityAt = now
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update server state")
		return
	}
	s.monitor.BroadcastStatus(id, models.StatusRunning)
	writeJSON(w, http.StatusOK, map[string]any{"server": updated})
}

func (s *Server) handleStopServer(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	rt := s.mgr.ForServer(&srv)
	if err := rt.Stop(r.Context(), &srv); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to stop server: "+err.Error())
		return
	}
	updated, err := s.store.UpdateServer(id, func(cur *models.GameServer) {
		cur.Status = models.StatusStopped
		cur.CPUPercent = 0
		cur.MemoryUsedMb = 0
		cur.OnlinePlayers = 0
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update server state")
		return
	}
	s.monitor.BroadcastStatus(id, models.StatusStopped)
	writeJSON(w, http.StatusOK, map[string]any{"server": updated})
}

func (s *Server) handleRestartServer(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	rt := s.mgr.ForServer(&srv)
	if err := rt.Restart(r.Context(), &srv); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to restart server: "+err.Error())
		return
	}
	now := time.Now().UTC()
	updated, err := s.store.UpdateServer(id, func(cur *models.GameServer) {
		cur.Status = models.StatusRunning
		if srv.ContainerID != "" {
			cur.ContainerID = srv.ContainerID
		}
		cur.LastActivityAt = now
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update server state")
		return
	}
	s.monitor.BroadcastStatus(id, models.StatusRunning)
	writeJSON(w, http.StatusOK, map[string]any{"server": updated})
}

func (s *Server) handleGetMetrics(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	rt := s.mgr.ForServer(&srv)
	current, history, players := s.monitor.GetSnapshot(id, srv.MemoryLimitMb)
	if len(history) == 0 {
		if pt, err := rt.GetMetrics(r.Context(), &srv); err == nil {
			current = pt
		}
		if ply, err := rt.GetPlayers(r.Context(), &srv); err == nil && ply != nil {
			players = ply
			if srv.Status == models.StatusRunning {
				current.OnlinePlayers = len(ply)
			}
		}
	}
	if history == nil {
		history = []models.MetricsPoint{}
	}
	if players == nil {
		players = []models.OnlinePlayer{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"current": current,
		"history": history,
		"players": players,
	})
}

func (s *Server) handleGetLogs(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	tail := 100
	if raw := r.URL.Query().Get("tail"); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil && parsed > 0 && parsed <= 1000 {
			tail = parsed
		}
	}
	logs, err := s.mgr.ForServer(&srv).GetLogs(r.Context(), &srv, tail)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load logs: "+err.Error())
		return
	}
	if logs == nil {
		logs = []models.ConsoleLogEntry{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"logs": logs})
}

func (s *Server) handleSendCommand(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	var req struct {
		Command string `json:"command"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	req.Command = strings.TrimSpace(req.Command)
	if req.Command == "" {
		writeError(w, http.StatusBadRequest, "command is required")
		return
	}
	out, err := s.mgr.ForServer(&srv).SendCommand(r.Context(), &srv, req.Command)
	if err != nil {
		writeError(w, http.StatusConflict, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"output":    out,
		"timestamp": time.Now().UTC(),
	})
}

func (s *Server) handleGetConfig(w http.ResponseWriter, r *http.Request) {
	srv, err := s.store.GetServer(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"config": srv.Config})
}

// configUpdateRequest is the PUT /config body. Every field is a pointer (or a
// map/slice, which decodes to nil when omitted) so omitted fields can be told
// apart from fields explicitly set to an empty/zero value.
type configUpdateRequest struct {
	Properties       map[string]string `json:"properties"`
	EnvVars          map[string]string `json:"envVars"`
	VolumeMounts     []string          `json:"volumeMounts"`
	StartupCommand   *string           `json:"startupCommand"`
	WhitelistEnabled *bool             `json:"whitelistEnabled"`
	Whitelist        []string          `json:"whitelist"`
	AutoSleep        *struct {
		Enabled         *bool `json:"enabled"`
		IdleMinutes     *int  `json:"idleMinutes"`
		ScheduleEnabled *bool `json:"scheduleEnabled"`
		SleepStartHour  *int  `json:"sleepStartHour"`
		SleepEndHour    *int  `json:"sleepEndHour"`
	} `json:"autoSleep"`
}

// apply overlays only the fields present in the request onto cfg. A field sent
// as an empty value ({} / [] / "" / false) clears it; an omitted or null field
// keeps the current value.
func (r configUpdateRequest) apply(cfg *models.ServerConfig) {
	if r.Properties != nil {
		cfg.Properties = r.Properties
	}
	if r.EnvVars != nil {
		cfg.EnvVars = r.EnvVars
	}
	if r.VolumeMounts != nil {
		cfg.VolumeMounts = r.VolumeMounts
	}
	if r.StartupCommand != nil {
		cfg.StartupCommand = *r.StartupCommand
	}
	if r.WhitelistEnabled != nil {
		cfg.WhitelistEnabled = *r.WhitelistEnabled
	}
	if r.Whitelist != nil {
		cfg.Whitelist = r.Whitelist
	}
	if a := r.AutoSleep; a != nil {
		if a.Enabled != nil {
			cfg.AutoSleep.Enabled = *a.Enabled
		}
		if a.IdleMinutes != nil {
			cfg.AutoSleep.IdleMinutes = *a.IdleMinutes
		}
		if a.ScheduleEnabled != nil {
			cfg.AutoSleep.ScheduleEnabled = *a.ScheduleEnabled
		}
		if a.SleepStartHour != nil {
			cfg.AutoSleep.SleepStartHour = *a.SleepStartHour
		}
		if a.SleepEndHour != nil {
			cfg.AutoSleep.SleepEndHour = *a.SleepEndHour
		}
	}
}

func (s *Server) handleUpdateConfig(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var req configUpdateRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}

	if err := validateNumericProperties(req.Properties); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}

	updated, err := s.store.UpdateServer(id, func(cur *models.GameServer) {
		cfg := models.CloneServerConfig(cur.Config)
		req.apply(&cfg)
		cur.Config = models.CloneServerConfig(cfg)
		if req.Properties != nil {
			if mp, ok := req.Properties["max-players"]; ok {
				if n, err := strconv.Atoi(mp); err == nil && n > 0 {
					cur.MaxPlayers = n
				}
			}
		}
	})
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeError(w, http.StatusNotFound, "server not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "failed to update config")
		return
	}

	if syncer, ok := s.mgr.ForServer(&updated).(runtime.ConfigSyncer); ok {
		syncer.SyncConfig(&updated)
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"config": updated.Config,
		"server": updated,
	})
}

func (s *Server) handleListBackups(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if _, err := s.store.GetServer(id); err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	backups := s.store.ListBackups(id)
	writeJSON(w, http.StatusOK, map[string]any{"backups": backups})
}

func (s *Server) handleCreateBackup(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	var req struct {
		Label string `json:"label"`
	}
	// Body is optional for creating a backup.
	if r.Body != nil && r.ContentLength != 0 {
		_ = decodeJSON(r, &req)
	}

	rec, err := s.mgr.ForServer(&srv).CreateBackup(r.Context(), &srv, req.Label)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to create backup: "+err.Error())
		return
	}
	if err := s.store.AddBackup(rec); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to record backup")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"backup": rec})
}

func (s *Server) handleRestoreBackup(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	backupID := r.PathValue("backupId")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	backup, err := s.store.GetBackup(id, backupID)
	if err != nil {
		writeError(w, http.StatusNotFound, "backup not found")
		return
	}
	if err := s.mgr.ForServer(&srv).RestoreBackup(r.Context(), &srv, backup); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to restore backup: "+err.Error())
		return
	}
	updated, _ := s.store.UpdateServer(id, func(cur *models.GameServer) {
		cur.LastActivityAt = time.Now().UTC()
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"server":  updated,
		"message": fmt.Sprintf("Restored backup %s (%s)", backup.ID, backup.Label),
	})
}

func (s *Server) handleDeleteBackup(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	backupID := r.PathValue("backupId")
	removed, err := s.store.DeleteBackup(id, backupID)
	if err != nil {
		writeError(w, http.StatusNotFound, "backup not found")
		return
	}
	if removed.FilePath != "" {
		_ = os.Remove(removed.FilePath)
	}
	w.WriteHeader(http.StatusNoContent)
}
