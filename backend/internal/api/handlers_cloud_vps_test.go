package api

import (
	"net/http"
	"strings"
	"testing"

	"github.com/koan0717/ios-game-server-app/backend/internal/config"
)

func enableCloudVPS(c *config.Config) { c.CloudVPSEnabled = true }

// The paid Cloud VPS feature is unreleased: without CLOUD_VPS_ENABLED the
// routes must not exist at all.
func TestCloudVpsDisabledByDefault(t *testing.T) {
	env := newTestEnv(t)
	res := doJSON(t, env.server.Client(), http.MethodGet, env.server.URL+"/api/v1/cloud-vps/catalog", env.token, nil)
	defer res.Body.Close()
	if res.StatusCode == http.StatusOK {
		t.Fatalf("cloud-vps catalog should be unavailable by default, got HTTP %d", res.StatusCode)
	}
}

func TestCloudVpsMethodALifecycle(t *testing.T) {
	env := newTestEnv(t, enableCloudVPS)
	client := env.server.Client()
	base := env.server.URL

	// 1. Catalog returns 4 Method A plans and 4 regions.
	catResp := doJSON(t, client, http.MethodGet, base+"/api/v1/cloud-vps/catalog", env.token, nil)
	if catResp.StatusCode != http.StatusOK {
		t.Fatalf("catalog status = %d", catResp.StatusCode)
	}
	var cat struct {
		Method  string `json:"method"`
		Regions []struct {
			Code string `json:"code"`
		} `json:"regions"`
		Plans []struct {
			ID        string `json:"id"`
			RetailJpy int    `json:"retailJpy"`
		} `json:"plans"`
	}
	decodeBody(t, catResp, &cat)
	if cat.Method != "method_a_dedicated_vps" {
		t.Fatalf("unexpected method: %q", cat.Method)
	}
	if len(cat.Regions) != 4 {
		t.Fatalf("expected 4 regions, got %d", len(cat.Regions))
	}
	if len(cat.Plans) != 4 {
		t.Fatalf("expected 4 plans, got %d", len(cat.Plans))
	}

	// 2. Provision a dedicated VPS (Method A) and auto-create linked host + server.
	orderResp := doJSON(t, client, http.MethodPost, base+"/api/v1/cloud-vps/orders", env.token, map[string]any{
		"name":           "Friends Dedicated MOD",
		"planId":         "vps_mod_8g",
		"region":         "nrt",
		"templateId":     "minecraft-java",
		"billingChannel": "stripe_web",
		"autoStart":      true,
	})
	if orderResp.StatusCode != http.StatusCreated {
		t.Fatalf("create order status = %d", orderResp.StatusCode)
	}
	var created struct {
		Instance struct {
			ID               string `json:"id"`
			Status           string `json:"status"`
			HostNodeID       string `json:"hostNodeId"`
			ServerID         string `json:"serverId"`
			SshDisabled      bool   `json:"sshDisabled"`
			CloudInitPreview string `json:"cloudInitPreview"`
			RetailJpy        int    `json:"retailJpy"`
		} `json:"instance"`
		Host struct {
			ID string `json:"id"`
		} `json:"host"`
		Server struct {
			ID            string `json:"id"`
			Status        string `json:"status"`
			MemoryLimitMb int    `json:"memoryLimitMb"`
		} `json:"server"`
	}
	decodeBody(t, orderResp, &created)
	instID := created.Instance.ID
	if instID == "" || created.Host.ID == "" || created.Server.ID == "" {
		t.Fatalf("missing IDs in order response: %+v", created)
	}
	if !created.Instance.SshDisabled {
		t.Fatalf("expected sshDisabled=true")
	}
	if !strings.Contains(created.Instance.CloudInitPreview, "ssh_pwauth: false") {
		t.Fatalf("cloud-init missing hardened ssh config")
	}
	if created.Server.MemoryLimitMb != 8192 {
		t.Fatalf("expected 8192 MB server memory limit, got %d", created.Server.MemoryLimitMb)
	}
	if created.Instance.Status != "active" || created.Server.Status != "running" {
		t.Fatalf("expected active/running, got %s/%s", created.Instance.Status, created.Server.Status)
	}

	// 3. Power stop & start sync linked GameServer status.
	stopResp := doJSON(t, client, http.MethodPost, base+"/api/v1/cloud-vps/instances/"+instID+"/power", env.token, map[string]any{
		"action": "stop",
	})
	if stopResp.StatusCode != http.StatusOK {
		t.Fatalf("stop status = %d", stopResp.StatusCode)
	}
	var srvState struct {
		Server struct {
			Status string `json:"status"`
		} `json:"server"`
	}
	getSrvResp := doJSON(t, client, http.MethodGet, base+"/api/v1/servers/"+created.Server.ID, env.token, nil)
	if getSrvResp.StatusCode != http.StatusOK {
		t.Fatalf("get server after stop status = %d", getSrvResp.StatusCode)
	}
	decodeBody(t, getSrvResp, &srvState)
	if srvState.Server.Status != "stopped" {
		t.Fatalf("expected linked server stopped, got %s", srvState.Server.Status)
	}

	startResp := doJSON(t, client, http.MethodPost, base+"/api/v1/cloud-vps/instances/"+instID+"/power", env.token, map[string]any{
		"action": "start",
	})
	if startResp.StatusCode != http.StatusOK {
		t.Fatalf("start status = %d", startResp.StatusCode)
	}
	getSrvResp = doJSON(t, client, http.MethodGet, base+"/api/v1/servers/"+created.Server.ID, env.token, nil)
	if getSrvResp.StatusCode != http.StatusOK {
		t.Fatalf("get server after start status = %d", getSrvResp.StatusCode)
	}
	decodeBody(t, getSrvResp, &srvState)
	if srvState.Server.Status != "running" {
		t.Fatalf("expected linked server running, got %s", srvState.Server.Status)
	}

	// 4. Stripe invoice.payment_failed webhook suspends VPS & stops linked server.
	whResp := doJSON(t, client, http.MethodPost, base+"/api/v1/cloud-vps/webhooks/stripe", "", map[string]any{
		"type": "invoice.payment_failed",
		"data": map[string]any{
			"object": map[string]any{
				"metadata": map[string]string{
					"instance_id": instID,
				},
			},
		},
	})
	if whResp.StatusCode != http.StatusOK {
		t.Fatalf("webhook status = %d", whResp.StatusCode)
	}
	listResp := doJSON(t, client, http.MethodGet, base+"/api/v1/cloud-vps/instances", env.token, nil)
	if listResp.StatusCode != http.StatusOK {
		t.Fatalf("list instances status = %d", listResp.StatusCode)
	}
	var listed struct {
		Instances []struct {
			ID            string `json:"id"`
			Status        string `json:"status"`
			BillingStatus string `json:"billingStatus"`
		} `json:"instances"`
	}
	decodeBody(t, listResp, &listed)
	if len(listed.Instances) != 1 || listed.Instances[0].Status != "suspended" || listed.Instances[0].BillingStatus != "past_due" {
		t.Fatalf("expected suspended/past_due instance, got %+v", listed.Instances)
	}
	getSrvResp = doJSON(t, client, http.MethodGet, base+"/api/v1/servers/"+created.Server.ID, env.token, nil)
	if getSrvResp.StatusCode != http.StatusOK {
		t.Fatalf("get server after webhook status = %d", getSrvResp.StatusCode)
	}
	decodeBody(t, getSrvResp, &srvState)
	if srvState.Server.Status != "stopped" {
		t.Fatalf("expected linked server stopped after payment failure, got %s", srvState.Server.Status)
	}

	// 5. Delete destroys VPS and cleans up linked host and server.
	delResp := doJSON(t, client, http.MethodDelete, base+"/api/v1/cloud-vps/instances/"+instID, env.token, nil)
	if delResp.StatusCode != http.StatusOK {
		t.Fatalf("delete status = %d", delResp.StatusCode)
	}
	listResp = doJSON(t, client, http.MethodGet, base+"/api/v1/cloud-vps/instances", env.token, nil)
	decodeBody(t, listResp, &listed)
	if len(listed.Instances) != 0 {
		t.Fatalf("expected cloud instance deleted, got %+v", listed.Instances)
	}
	getSrvResp = doJSON(t, client, http.MethodGet, base+"/api/v1/servers/"+created.Server.ID, env.token, nil)
	if getSrvResp.StatusCode != http.StatusNotFound {
		t.Fatalf("expected linked server 404 after delete, got %d", getSrvResp.StatusCode)
	}
	hostsResp := doJSON(t, client, http.MethodGet, base+"/api/v1/hosts", env.token, nil)
	var hostsOut struct {
		Hosts []struct {
			ID string `json:"id"`
		} `json:"hosts"`
	}
	decodeBody(t, hostsResp, &hostsOut)
	for _, h := range hostsOut.Hosts {
		if h.ID == created.Host.ID {
			t.Fatalf("expected linked host %s deleted", created.Host.ID)
		}
	}
}
