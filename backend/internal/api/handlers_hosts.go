package api

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
)

func (s *Server) handleListHosts(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"hosts": s.store.ListHosts(),
	})
}

func (s *Server) handleHostSystemInfo(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, collectHostSystemInfo(s.mgr.ContainerMode(), s.cfg.Port))
}

func (s *Server) handleCreateHost(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name    string   `json:"name"`
		BaseURL string   `json:"baseUrl"`
		APIKey  string   `json:"apiKey"`
		Region  string   `json:"region"`
		Tags    []string `json:"tags"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	req.Name = strings.TrimSpace(req.Name)
	req.BaseURL = strings.TrimRight(strings.TrimSpace(req.BaseURL), "/")
	if req.Name == "" || req.BaseURL == "" {
		writeError(w, http.StatusBadRequest, "name and baseUrl are required")
		return
	}
	if req.Region == "" {
		req.Region = "custom"
	}
	if req.Tags == nil {
		req.Tags = []string{}
	}

	host, err := s.store.CreateHost(models.HostNode{
		Name:    req.Name,
		BaseURL: req.BaseURL,
		APIKey:  strings.TrimSpace(req.APIKey),
		Region:  strings.TrimSpace(req.Region),
		Tags:    req.Tags,
		IsLocal: false,
		Status:  models.HostStatusUnknown,
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to create host")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"host": host})
}

func (s *Server) handleUpdateHost(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	existing, err := s.store.GetHost(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "host not found")
		return
	}

	var req struct {
		Name    *string   `json:"name"`
		BaseURL *string   `json:"baseUrl"`
		APIKey  *string   `json:"apiKey"`
		Region  *string   `json:"region"`
		Tags    *[]string `json:"tags"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	if req.Name != nil && strings.TrimSpace(*req.Name) != "" {
		existing.Name = strings.TrimSpace(*req.Name)
	}
	if req.BaseURL != nil && strings.TrimSpace(*req.BaseURL) != "" {
		existing.BaseURL = strings.TrimRight(strings.TrimSpace(*req.BaseURL), "/")
	}
	if req.APIKey != nil {
		existing.APIKey = strings.TrimSpace(*req.APIKey)
	}
	if req.Region != nil {
		existing.Region = strings.TrimSpace(*req.Region)
	}
	if req.Tags != nil {
		existing.Tags = append([]string{}, (*req.Tags)...)
	}

	updated, err := s.store.UpdateHost(existing)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update host")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"host": updated})
}

func (s *Server) handleDeleteHost(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if err := s.store.DeleteHost(id); err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeError(w, http.StatusNotFound, "host not found")
			return
		}
		if errors.Is(err, store.ErrProtectedHost) {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "failed to delete host")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) handlePingHost(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	host, err := s.store.GetHost(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "host not found")
		return
	}

	start := time.Now()
	if host.IsLocal {
		dockerAvail := s.mgr.RefreshDockerPing(r.Context())
		latency := max(time.Since(start).Milliseconds(), 1)
		host.Status = models.HostStatusOnline
		host.LatencyMs = latency
		host.DockerAvailable = dockerAvail
		_, _ = s.store.UpdateHost(host)

		writeJSON(w, http.StatusOK, models.HostPingResult{
			Reachable:       true,
			LatencyMs:       latency,
			RuntimeMode:     s.mgr.ContainerMode(),
			DockerAvailable: dockerAvail,
		})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	targetURL := strings.TrimRight(host.BaseURL, "/") + "/api/v1/health"
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodGet, targetURL, nil)
	if err != nil {
		host.Status = models.HostStatusOffline
		_, _ = s.store.UpdateHost(host)
		writeJSON(w, http.StatusOK, models.HostPingResult{
			Reachable: false,
			Error:     err.Error(),
		})
		return
	}
	if host.APIKey != "" {
		httpReq.Header.Set("Authorization", "Bearer "+host.APIKey)
		httpReq.Header.Set("X-API-Key", host.APIKey)
	}

	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Do(httpReq)
	latency := time.Since(start).Milliseconds()
	if err != nil {
		host.Status = models.HostStatusOffline
		host.LatencyMs = latency
		_, _ = s.store.UpdateHost(host)
		writeJSON(w, http.StatusOK, models.HostPingResult{
			Reachable: false,
			LatencyMs: latency,
			Error:     err.Error(),
		})
		return
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		host.Status = models.HostStatusOffline
		host.LatencyMs = latency
		_, _ = s.store.UpdateHost(host)
		writeJSON(w, http.StatusOK, models.HostPingResult{
			Reachable: false,
			LatencyMs: latency,
			Error:     "health endpoint returned HTTP " + http.StatusText(resp.StatusCode),
		})
		return
	}

	var health models.HealthResponse
	_ = json.NewDecoder(resp.Body).Decode(&health)

	host.Status = models.HostStatusOnline
	host.LatencyMs = latency
	host.DockerAvailable = health.DockerAvailable
	_, _ = s.store.UpdateHost(host)

	writeJSON(w, http.StatusOK, models.HostPingResult{
		Reachable:       true,
		LatencyMs:       latency,
		RuntimeMode:     health.RuntimeMode,
		DockerAvailable: health.DockerAvailable,
	})
}
