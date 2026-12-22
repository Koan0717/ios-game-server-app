package api

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/koan0717/ios-game-server-app/backend/internal/auth"
	"github.com/koan0717/ios-game-server-app/backend/internal/cloudvps"
	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
	"github.com/koan0717/ios-game-server-app/backend/internal/templates"
)

const maxActiveCloudVpsPerUser = 5

func randomHexKey(nBytes int) string {
	buf := make([]byte, nBytes)
	if _, err := rand.Read(buf); err != nil {
		return uuid.NewString()
	}
	return hex.EncodeToString(buf)
}

func (s *Server) handleGetCloudVpsCatalog(w http.ResponseWriter, _ *http.Request) {
	cat := cloudvps.Catalog(
		s.vpsProvider.Name(),
		s.vpsProvider.IsLive(),
		s.cfg.StripeSecretKey != "",
		s.cfg.VPSMarginPercent,
		s.cfg.VPSFxUsdJpy,
	)
	writeJSON(w, http.StatusOK, cat)
}

func (s *Server) handleListCloudVpsInstances(w http.ResponseWriter, r *http.Request) {
	userID, _ := auth.UserIDFromContext(r.Context())
	instances := s.store.ListCloudInstances(userID)
	writeJSON(w, http.StatusOK, map[string]any{
		"instances": instances,
	})
}

func (s *Server) handleCreateCloudVpsOrder(w http.ResponseWriter, r *http.Request) {
	userID, _ := auth.UserIDFromContext(r.Context())

	var req struct {
		Name           string `json:"name"`
		PlanID         string `json:"planId"`
		Region         string `json:"region"`
		TemplateID     string `json:"templateId"`
		BillingChannel string `json:"billingChannel"`
		AutoStart      *bool  `json:"autoStart"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}

	req.Name = strings.TrimSpace(req.Name)
	req.PlanID = strings.TrimSpace(req.PlanID)
	req.Region = strings.ToLower(strings.TrimSpace(req.Region))
	req.TemplateID = strings.TrimSpace(req.TemplateID)
	if req.TemplateID == "" {
		req.TemplateID = "minecraft-java"
	}
	req.BillingChannel = strings.ToLower(strings.TrimSpace(req.BillingChannel))
	switch req.BillingChannel {
	case "", "stripe_web":
		req.BillingChannel = "stripe_web"
	case "apple_iap", "google_play":
	default:
		writeError(w, http.StatusBadRequest, "unsupported billingChannel")
		return
	}

	plan, ok := cloudvps.FindPlan(req.PlanID, s.vpsProvider.Name(), s.cfg.VPSMarginPercent, s.cfg.VPSFxUsdJpy)
	if !ok {
		writeError(w, http.StatusBadRequest, "unknown planId: "+req.PlanID)
		return
	}
	region, ok := cloudvps.FindRegion(req.Region)
	if !ok {
		writeError(w, http.StatusBadRequest, "unknown region: "+req.Region)
		return
	}
	tpl, ok := templates.Find(req.TemplateID)
	if !ok {
		tpl, _ = templates.Find("minecraft-java")
	}

	// Enforce per-user active dedicated VPS quota.
	existing := s.store.ListCloudInstances(userID)
	activeCount := 0
	for _, inst := range existing {
		if inst.Status != "terminated" {
			activeCount++
		}
	}
	if activeCount >= maxActiveCloudVpsPerUser {
		writeError(w, http.StatusConflict, fmt.Sprintf("active dedicated VPS limit reached (%d)", maxActiveCloudVpsPerUser))
		return
	}

	if req.Name == "" {
		req.Name = fmt.Sprintf("%s (%s)", plan.Name, region.Name)
	}
	autoStart := true
	if req.AutoStart != nil {
		autoStart = *req.AutoStart
	}

	agentAPIKey := "gf_agent_" + randomHexKey(16)
	cloudInit := cloudvps.BuildCloudInit(req.Name, tpl.ID, tpl.DefaultPort, agentAPIKey)

	provRes, err := s.vpsProvider.Provision(r.Context(), cloudvps.ProvisionRequest{
		Label:      req.Name,
		Region:     region.Code,
		PlanCode:   plan.ProviderPlanCode,
		CloudInit:  cloudInit,
		TemplateID: tpl.ID,
		GamePort:   tpl.DefaultPort,
	})
	if err != nil {
		writeError(w, http.StatusBadGateway, "failed to provision dedicated VPS: "+err.Error())
		return
	}

	now := time.Now().UTC()
	connectAddr := fmt.Sprintf("%s:%d", provRes.Hostname, tpl.DefaultPort)

	hostNode, err := s.store.CreateHost(models.HostNode{
		Name:            fmt.Sprintf("[VPS] %s", req.Name),
		BaseURL:         fmt.Sprintf("https://%s:8443", provRes.Hostname),
		APIKey:          agentAPIKey,
		Region:          region.Code,
		Tags:            []string{"cloud-vps", "dedicated", s.vpsProvider.Name(), region.Code},
		IsLocal:         false,
		Status:          models.HostStatusOnline,
		LatencyMs:       18,
		DockerAvailable: true,
		CreatedAt:       now,
	})
	if err != nil {
		_ = s.vpsProvider.Destroy(r.Context(), provRes.ExternalID)
		writeError(w, http.StatusInternalServerError, "failed to create linked host node")
		return
	}

	srvStatus := models.StatusStopped
	instStatus := "stopped"
	if autoStart {
		srvStatus = models.StatusRunning
		instStatus = "active"
	}

	props := make(map[string]string, len(tpl.DefaultProperties))
	for k, v := range tpl.DefaultProperties {
		props[k] = v
	}
	envVars := make(map[string]string, len(tpl.DefaultEnv))
	for k, v := range tpl.DefaultEnv {
		envVars[k] = v
	}

	srv, err := s.store.CreateServer(models.GameServer{
		Name:           req.Name,
		TemplateID:     tpl.ID,
		TemplateName:   tpl.Name,
		Category:       tpl.Category,
		HostID:         hostNode.ID,
		Status:         srvStatus,
		RuntimeType:    models.RuntimeDocker,
		ContainerID:    "vps-" + uuid.NewString()[:8],
		ConnectAddress: connectAddr,
		Port:           tpl.DefaultPort,
		Protocol:       tpl.Protocol,
		DockerImage:    tpl.DockerImage,
		DockerTag:      tpl.DefaultTag,
		MaxPlayers:     tpl.DefaultMaxPlayers,
		MemoryLimitMb:  plan.MemoryGb * 1024,
		CPULimitCores:  float64(plan.VCPU),
		Config: models.ServerConfig{
			Properties:   props,
			EnvVars:      envVars,
			VolumeMounts: []string{},
			Whitelist:    []string{},
			AutoSleep:    models.DefaultAutoSleep(),
		},
		LastActivityAt: now,
		CreatedAt:      now,
		UpdatedAt:      now,
	})
	if err != nil {
		_ = s.store.DeleteHost(hostNode.ID)
		_ = s.vpsProvider.Destroy(r.Context(), provRes.ExternalID)
		writeError(w, http.StatusInternalServerError, "failed to create linked game server")
		return
	}

	inst, err := s.store.CreateCloudInstance(models.CloudVpsInstance{
		UserID:           userID,
		Name:             req.Name,
		Provider:         s.vpsProvider.Name(),
		ProviderMode:     provRes.Mode,
		ExternalID:       provRes.ExternalID,
		PlanID:           plan.ID,
		PlanName:         plan.Name,
		Region:           region.Code,
		RegionName:       region.Name,
		TemplateID:       tpl.ID,
		TemplateName:     tpl.Name,
		Status:           instStatus,
		IPv4:             provRes.IPv4,
		Hostname:         provRes.Hostname,
		GamePort:         tpl.DefaultPort,
		ConnectAddress:   connectAddr,
		HostNodeID:       hostNode.ID,
		ServerID:         srv.ID,
		VCPU:             plan.VCPU,
		MemoryGb:         plan.MemoryGb,
		StorageGb:        plan.StorageGb,
		WholesaleUsd:     plan.WholesaleUsd,
		RetailJpy:        plan.RetailJpy,
		MarginJpy:        plan.MarginJpy,
		BillingChannel:   req.BillingChannel,
		BillingStatus:    "active",
		NextBillingAt:    now.AddDate(0, 1, 0),
		SshDisabled:      true,
		CloudInitPreview: cloudInit,
		CreatedAt:        now,
		UpdatedAt:        now,
	})
	if err != nil {
		_ = s.store.DeleteServer(srv.ID)
		_ = s.store.DeleteHost(hostNode.ID)
		_ = s.vpsProvider.Destroy(r.Context(), provRes.ExternalID)
		writeError(w, http.StatusInternalServerError, "failed to save dedicated VPS record")
		return
	}

	checkoutMode := "simulated"
	if s.cfg.StripeSecretKey != "" && req.BillingChannel == "stripe_web" {
		checkoutMode = "live"
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"instance":     inst,
		"host":         hostNode,
		"server":       srv,
		"checkoutMode": checkoutMode,
	})
}

func (s *Server) handlePowerCloudVpsInstance(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	userID, _ := auth.UserIDFromContext(r.Context())

	inst, err := s.store.GetCloudInstance(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "cloud VPS instance not found")
		return
	}
	if inst.UserID != "" && userID != "" && inst.UserID != userID {
		writeError(w, http.StatusForbidden, "forbidden")
		return
	}

	var req struct {
		Action string `json:"action"` // "start" | "stop" | "reboot"
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	action := strings.ToLower(strings.TrimSpace(req.Action))
	if action != "start" && action != "stop" && action != "reboot" {
		writeError(w, http.StatusBadRequest, "action must be start, stop, or reboot")
		return
	}

	if err := s.vpsProvider.PowerAction(r.Context(), inst.ExternalID, action); err != nil {
		writeError(w, http.StatusBadGateway, "power action failed: "+err.Error())
		return
	}

	nextInstStatus := "active"
	nextSrvStatus := models.StatusRunning
	if action == "stop" {
		nextInstStatus = "stopped"
		nextSrvStatus = models.StatusStopped
	}

	updated, err := s.store.UpdateCloudInstance(id, func(cur *models.CloudVpsInstance) {
		cur.Status = nextInstStatus
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update VPS status")
		return
	}

	if updated.ServerID != "" {
		_, _ = s.store.UpdateServer(updated.ServerID, func(srv *models.GameServer) {
			srv.Status = nextSrvStatus
			if nextSrvStatus == models.StatusStopped {
				srv.CPUPercent = 0
				srv.MemoryUsedMb = 0
				srv.OnlinePlayers = 0
			}
		})
	}
	if updated.HostNodeID != "" {
		if h, err := s.store.GetHost(updated.HostNodeID); err == nil {
			if action == "stop" {
				h.Status = models.HostStatusOffline
			} else {
				h.Status = models.HostStatusOnline
			}
			_, _ = s.store.UpdateHost(h)
		}
	}

	writeJSON(w, http.StatusOK, map[string]any{"instance": updated})
}

func (s *Server) handleDeleteCloudVpsInstance(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	userID, _ := auth.UserIDFromContext(r.Context())

	inst, err := s.store.GetCloudInstance(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "cloud VPS instance not found")
		return
	}
	if inst.UserID != "" && userID != "" && inst.UserID != userID {
		writeError(w, http.StatusForbidden, "forbidden")
		return
	}

	_ = s.vpsProvider.Destroy(r.Context(), inst.ExternalID)
	if inst.ServerID != "" {
		if err := s.store.DeleteServer(inst.ServerID); err != nil && !errors.Is(err, store.ErrNotFound) {
			// Best-effort cleanup; proceed with removing VPS record.
		}
	}
	if inst.HostNodeID != "" {
		_ = s.store.DeleteHost(inst.HostNodeID)
	}
	if err := s.store.DeleteCloudInstance(id); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to delete cloud VPS record")
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"deleted": true,
		"id":      id,
	})
}

func verifyStripeSignature(payload []byte, sigHeader, secret string) bool {
	if secret == "" {
		return true
	}
	if sigHeader == "" {
		return false
	}
	var timestamp, v1 string
	for _, part := range strings.Split(sigHeader, ",") {
		kv := strings.SplitN(strings.TrimSpace(part), "=", 2)
		if len(kv) != 2 {
			continue
		}
		if kv[0] == "t" {
			timestamp = kv[1]
		} else if kv[0] == "v1" {
			v1 = kv[1]
		}
	}
	if timestamp == "" || v1 == "" {
		return false
	}
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(timestamp + "."))
	mac.Write(payload)
	expected := hex.EncodeToString(mac.Sum(nil))
	return hmac.Equal([]byte(strings.ToLower(v1)), []byte(strings.ToLower(expected)))
}

func (s *Server) handleCloudVpsStripeWebhook(w http.ResponseWriter, r *http.Request) {
	body, err := io.ReadAll(io.LimitReader(r.Body, 1<<20))
	if err != nil {
		writeError(w, http.StatusBadRequest, "failed to read webhook body")
		return
	}
	if !verifyStripeSignature(body, r.Header.Get("Stripe-Signature"), s.cfg.StripeWebhookSecret) {
		writeError(w, http.StatusUnauthorized, "invalid stripe signature")
		return
	}

	var event struct {
		Type string `json:"type"`
		Data struct {
			Object struct {
				Metadata map[string]string `json:"metadata"`
			} `json:"object"`
		} `json:"data"`
	}
	if err := json.Unmarshal(body, &event); err != nil {
		writeError(w, http.StatusBadRequest, "invalid webhook JSON")
		return
	}

	instID := strings.TrimSpace(event.Data.Object.Metadata["instance_id"])
	if instID == "" {
		writeJSON(w, http.StatusOK, map[string]any{"received": true, "ignored": true})
		return
	}

	inst, err := s.store.GetCloudInstance(instID)
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{"received": true, "instanceFound": false})
		return
	}

	switch event.Type {
	case "invoice.payment_failed":
		_ = s.vpsProvider.PowerAction(r.Context(), inst.ExternalID, "stop")
		_, _ = s.store.UpdateCloudInstance(instID, func(cur *models.CloudVpsInstance) {
			cur.Status = "suspended"
			cur.BillingStatus = "past_due"
		})
		if inst.ServerID != "" {
			_, _ = s.store.UpdateServer(inst.ServerID, func(srv *models.GameServer) {
				srv.Status = models.StatusStopped
				srv.CPUPercent = 0
				srv.MemoryUsedMb = 0
				srv.OnlinePlayers = 0
			})
		}
		writeJSON(w, http.StatusOK, map[string]any{"received": true, "action": "suspended"})
	case "customer.subscription.deleted":
		_ = s.vpsProvider.Destroy(r.Context(), inst.ExternalID)
		if inst.ServerID != "" {
			_ = s.store.DeleteServer(inst.ServerID)
		}
		if inst.HostNodeID != "" {
			_ = s.store.DeleteHost(inst.HostNodeID)
		}
		_ = s.store.DeleteCloudInstance(instID)
		writeJSON(w, http.StatusOK, map[string]any{"received": true, "action": "deleted"})
	default:
		writeJSON(w, http.StatusOK, map[string]any{"received": true, "action": "noop"})
	}
}
