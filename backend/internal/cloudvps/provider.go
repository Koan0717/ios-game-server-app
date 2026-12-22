package cloudvps

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

// ProvisionRequest captures the parameters needed to create one dedicated VPS (Method A).
type ProvisionRequest struct {
	Label      string
	Region     string
	PlanCode   string
	CloudInit  string
	TemplateID string
	GamePort   int
}

// ProvisionResult contains the remote VPS identifiers and network address.
type ProvisionResult struct {
	ExternalID string
	IPv4       string
	Hostname   string
	Mode       string // "live" | "simulated"
}

// Provider abstracts a dedicated VPS vendor API (Vultr / Hetzner / DigitalOcean / Simulated).
type Provider interface {
	Name() string
	IsLive() bool
	Provision(ctx context.Context, req ProvisionRequest) (ProvisionResult, error)
	Destroy(ctx context.Context, externalID string) error
	PowerAction(ctx context.Context, externalID string, action string) error
}

// CatalogResponse is returned by GET /api/v1/cloud-vps/catalog.
type CatalogResponse struct {
	Method           string                  `json:"method"`
	Provider         string                  `json:"provider"`
	ProviderMode     string                  `json:"providerMode"` // "live" | "simulated"
	BillingMode      string                  `json:"billingMode"`  // "live" | "simulated"
	FxUsdJpy         float64                 `json:"fxUsdJpy"`
	MaxActivePerUser int                     `json:"maxActivePerUser"`
	Regions          []models.CloudVpsRegion `json:"regions"`
	Plans            []models.CloudVpsPlan   `json:"plans"`
}

// Regions returns the default dedicated VPS regions offered by GameForge.
func Regions() []models.CloudVpsRegion {
	return []models.CloudVpsRegion{
		{Code: "nrt", Name: "東京 (JP)", Country: "JP", PingHint: "約12〜20ms"},
		{Code: "sgp", Name: "シンガポール (SG)", Country: "SG", PingHint: "約65ms"},
		{Code: "lax", Name: "米国西部 (US)", Country: "US", PingHint: "約110ms"},
		{Code: "fra", Name: "フランクフルト (EU)", Country: "DE", PingHint: "約220ms"},
	}
}

// FindRegion looks up a region by code.
func FindRegion(code string) (models.CloudVpsRegion, bool) {
	code = strings.ToLower(strings.TrimSpace(code))
	for _, r := range Regions() {
		if r.Code == code {
			return r, true
		}
	}
	return models.CloudVpsRegion{}, false
}

type basePlanSpec struct {
	id                 string
	name               string
	vcpu               int
	memoryGb           int
	storageGb          int
	bandwidthTb        int
	recommendedPlayers string
	wholesaleUsd       float64
	defaultRetailJpy   int
	recommendedFor     string
	vultrCode          string
	hetznerCode        string
	doCode             string
}

var basePlans = []basePlanSpec{
	{
		id:                 "vps_basic_2g",
		name:               "専用VPS ベーシック 2GB",
		vcpu:               1,
		memoryGb:           2,
		storageGb:          50,
		bandwidthTb:        2,
		recommendedPlayers: "1〜4人",
		wholesaleUsd:       6.00,
		defaultRetailJpy:   1480,
		recommendedFor:     "バニラ少人数・統合版 Bedrock",
		vultrCode:          "vc2-1c-2gb",
		hetznerCode:        "cx22",
		doCode:             "s-1vcpu-2gb",
	},
	{
		id:                 "vps_std_4g",
		name:               "専用VPS スタンダード 4GB",
		vcpu:               2,
		memoryGb:           4,
		storageGb:          80,
		bandwidthTb:        3,
		recommendedPlayers: "4〜10人",
		wholesaleUsd:       12.00,
		defaultRetailJpy:   2780,
		recommendedFor:     "Java Paper / 軽量MOD / フレンド鯖",
		vultrCode:          "vc2-2c-4gb",
		hetznerCode:        "cx32",
		doCode:             "s-2vcpu-4gb",
	},
	{
		id:                 "vps_mod_8g",
		name:               "専用VPS MOD特化 8GB",
		vcpu:               4,
		memoryGb:           8,
		storageGb:          160,
		bandwidthTb:        4,
		recommendedPlayers: "8〜20人",
		wholesaleUsd:       24.00,
		defaultRetailJpy:   5280,
		recommendedFor:     "Forge / NeoForge / Palworld",
		vultrCode:          "vc2-4c-8gb",
		hetznerCode:        "cx42",
		doCode:             "s-4vcpu-8gb",
	},
	{
		id:                 "vps_pro_16g",
		name:               "専用VPS 大規模 16GB",
		vcpu:               6,
		memoryGb:           16,
		storageGb:          320,
		bandwidthTb:        5,
		recommendedPlayers: "20〜50人",
		wholesaleUsd:       48.00,
		defaultRetailJpy:   9800,
		recommendedFor:     "大規模MODパック・公開コミュニティ",
		vultrCode:          "vc2-6c-16gb",
		hetznerCode:        "cx52",
		doCode:             "s-8vcpu-16gb",
	},
}

func planCodeForProvider(spec basePlanSpec, providerName string) string {
	switch strings.ToLower(providerName) {
	case "hetzner":
		return spec.hetznerCode
	case "digitalocean":
		return spec.doCode
	default:
		return spec.vultrCode
	}
}

func buildPlanModel(spec basePlanSpec, providerName string, marginPercent int, fxUsdJpy float64) models.CloudVpsPlan {
	if fxUsdJpy <= 0 {
		fxUsdJpy = 155
	}
	costJpy := int(math.Round(spec.wholesaleUsd * fxUsdJpy))
	retailJpy := spec.defaultRetailJpy
	// Scale retail price cleanly only when operator explicitly overrides default 35% margin.
	if marginPercent >= 0 && marginPercent != 35 && marginPercent < 90 {
		target := float64(costJpy) / (1.0 - float64(marginPercent)/100.0)
		retailJpy = int(math.Ceil(target/100.0)) * 100
	}
	marginJpy := retailJpy - costJpy
	pct := 0.0
	if retailJpy > 0 {
		pct = math.Round((float64(marginJpy)/float64(retailJpy))*1000) / 10
	}
	return models.CloudVpsPlan{
		ID:                 spec.id,
		Name:               spec.name,
		Provider:           providerName,
		ProviderPlanCode:   planCodeForProvider(spec, providerName),
		VCPU:               spec.vcpu,
		MemoryGb:           spec.memoryGb,
		StorageGb:          spec.storageGb,
		BandwidthTb:        spec.bandwidthTb,
		RecommendedPlayers: spec.recommendedPlayers,
		WholesaleUsd:       spec.wholesaleUsd,
		RetailJpy:          retailJpy,
		MarginJpy:          marginJpy,
		MarginPercent:      pct,
		RecommendedFor:     spec.recommendedFor,
	}
}

// Catalog builds the full Method A dedicated VPS catalog with computed JPY margins.
func Catalog(providerName string, isLive, billingLive bool, marginPercent int, fxUsdJpy float64) CatalogResponse {
	plans := make([]models.CloudVpsPlan, 0, len(basePlans))
	for _, spec := range basePlans {
		plans = append(plans, buildPlanModel(spec, providerName, marginPercent, fxUsdJpy))
	}
	provMode := "simulated"
	if isLive {
		provMode = "live"
	}
	billMode := "simulated"
	if billingLive {
		billMode = "live"
	}
	return CatalogResponse{
		Method:           "method_a_dedicated_vps",
		Provider:         providerName,
		ProviderMode:     provMode,
		BillingMode:      billMode,
		FxUsdJpy:         fxUsdJpy,
		MaxActivePerUser: 5,
		Regions:          Regions(),
		Plans:            plans,
	}
}

// FindPlan resolves a Method A plan by ID.
func FindPlan(planID, providerName string, marginPercent int, fxUsdJpy float64) (models.CloudVpsPlan, bool) {
	id := strings.TrimSpace(planID)
	for _, spec := range basePlans {
		if spec.id == id {
			return buildPlanModel(spec, providerName, marginPercent, fxUsdJpy), true
		}
	}
	return models.CloudVpsPlan{}, false
}

// BuildCloudInit generates a hardened Ubuntu 24.04 cloud-init YAML that disables SSH
// password/root access, configures UFW for GameForge agent + game port only, and starts the agent.
func BuildCloudInit(label, templateID string, gamePort int, agentAPIKey string) string {
	safeLabel := strings.ReplaceAll(label, `"`, `'`)
	return fmt.Sprintf(`#cloud-config
# GameForge Method A Dedicated VPS Bootstrap
# Instance: %s | Template: %s
package_update: true
packages:
  - docker.io
  - ufw
  - ca-certificates
  - curl

ssh_pwauth: false
disable_root: true

write_files:
  - path: /etc/ssh/sshd_config.d/99-gameforge-hardened.conf
    permissions: '0644'
    content: |
      PasswordAuthentication no
      PermitRootLogin no
      AllowUsers gameforge-ops
  - path: /opt/gameforge/agent.env
    permissions: '0600'
    content: |
      GAMEFORGE_AGENT_KEY=%s
      GAMEFORGE_TEMPLATE=%s
      GAMEFORGE_GAME_PORT=%d

runcmd:
  - systemctl restart ssh || true
  - ufw default deny incoming
  - ufw default allow outgoing
  - ufw allow 8443/tcp comment 'GameForge Agent TLS'
  - ufw allow %d/tcp comment 'Game Server TCP'
  - ufw allow %d/udp comment 'Game Server UDP'
  - ufw --force enable
  - systemctl enable --now docker
  - docker pull ghcr.io/koan0717/gameforge-agent:latest || true
  - docker run -d --name gameforge-agent --restart unless-stopped --env-file /opt/gameforge/agent.env -p 8443:8443 -v /var/run/docker.sock:/var/run/docker.sock -v /var/lib/gameforge:/data ghcr.io/koan0717/gameforge-agent:latest || true
`, safeLabel, templateID, agentAPIKey, templateID, gamePort, gamePort, gamePort)
}

// NewProvider returns a live vendor HTTP client when an API key is configured for a supported
// provider, or a SimulatedProvider for zero-cost local development and testing.
func NewProvider(providerName, apiKey string) Provider {
	name := strings.ToLower(strings.TrimSpace(providerName))
	key := strings.TrimSpace(apiKey)
	client := &http.Client{Timeout: 25 * time.Second}
	if key != "" {
		switch name {
		case "vultr":
			return &vultrProvider{apiKey: key, client: client}
		case "hetzner":
			return &hetznerProvider{apiKey: key, client: client}
		case "digitalocean":
			return &digitalOceanProvider{apiKey: key, client: client}
		}
	}
	if name == "" {
		name = "simulated"
	}
	return &simulatedProvider{name: name, nextOctet: 20}
}

// ---------------- Simulated Provider ----------------

type simulatedProvider struct {
	mu        sync.Mutex
	name      string
	nextOctet int
}

func (p *simulatedProvider) Name() string { return p.name }
func (p *simulatedProvider) IsLive() bool { return false }

func (p *simulatedProvider) Provision(_ context.Context, req ProvisionRequest) (ProvisionResult, error) {
	p.mu.Lock()
	octet := p.nextOctet
	p.nextOctet++
	if p.nextOctet > 250 {
		p.nextOctet = 20
	}
	p.mu.Unlock()

	short := uuid.NewString()[:8]
	region := strings.ToLower(strings.TrimSpace(req.Region))
	if region == "" {
		region = "nrt"
	}
	return ProvisionResult{
		ExternalID: fmt.Sprintf("sim-%s-%s", p.name, short),
		IPv4:       fmt.Sprintf("203.0.113.%d", octet),
		Hostname:   fmt.Sprintf("%s-%s.gameforge.cloud", region, short),
		Mode:       "simulated",
	}, nil
}

func (p *simulatedProvider) Destroy(_ context.Context, _ string) error {
	return nil
}

func (p *simulatedProvider) PowerAction(_ context.Context, _ string, action string) error {
	switch action {
	case "start", "stop", "reboot":
		return nil
	default:
		return fmt.Errorf("unsupported power action: %s", action)
	}
}

// ---------------- Vultr v2 Provider ----------------

type vultrProvider struct {
	apiKey string
	client *http.Client
}

func (p *vultrProvider) Name() string { return "vultr" }
func (p *vultrProvider) IsLive() bool { return true }

func (p *vultrProvider) Provision(ctx context.Context, req ProvisionRequest) (ProvisionResult, error) {
	payload := map[string]any{
		"region":    req.Region,
		"plan":      req.PlanCode,
		"os_id":     2284, // Ubuntu 24.04 x64
		"label":     req.Label,
		"hostname":  fmt.Sprintf("gf-%s", uuid.NewString()[:8]),
		"user_data": base64.StdEncoding.EncodeToString([]byte(req.CloudInit)),
		"tags":      []string{"gameforge", "method-a"},
	}
	var out struct {
		Instance struct {
			ID     string `json:"id"`
			MainIP string `json:"main_ip"`
		} `json:"instance"`
	}
	if err := doProviderJSON(ctx, p.client, http.MethodPost, "https://api.vultr.com/v2/instances", "Bearer "+p.apiKey, payload, &out); err != nil {
		return ProvisionResult{}, err
	}
	short := out.Instance.ID
	if len(short) > 8 {
		short = short[:8]
	}
	return ProvisionResult{
		ExternalID: out.Instance.ID,
		IPv4:       out.Instance.MainIP,
		Hostname:   fmt.Sprintf("%s-%s.gameforge.cloud", req.Region, short),
		Mode:       "live",
	}, nil
}

func (p *vultrProvider) Destroy(ctx context.Context, externalID string) error {
	return doProviderJSON(ctx, p.client, http.MethodDelete, "https://api.vultr.com/v2/instances/"+externalID, "Bearer "+p.apiKey, nil, nil)
}

func (p *vultrProvider) PowerAction(ctx context.Context, externalID string, action string) error {
	var ep string
	switch action {
	case "start":
		ep = "start"
	case "stop":
		ep = "halt"
	case "reboot":
		ep = "reboot"
	default:
		return fmt.Errorf("unsupported action: %s", action)
	}
	return doProviderJSON(ctx, p.client, http.MethodPost, "https://api.vultr.com/v2/instances/"+externalID+"/"+ep, "Bearer "+p.apiKey, nil, nil)
}

// ---------------- Hetzner Cloud v1 Provider ----------------

type hetznerProvider struct {
	apiKey string
	client *http.Client
}

func (p *hetznerProvider) Name() string { return "hetzner" }
func (p *hetznerProvider) IsLive() bool { return true }

func hetznerLocation(region string) string {
	switch strings.ToLower(region) {
	case "nrt", "sgp":
		return "sin"
	case "lax":
		return "hil"
	default:
		return "fsn1"
	}
}

func (p *hetznerProvider) Provision(ctx context.Context, req ProvisionRequest) (ProvisionResult, error) {
	payload := map[string]any{
		"name":        fmt.Sprintf("gf-%s", uuid.NewString()[:8]),
		"server_type": req.PlanCode,
		"image":       "ubuntu-24.04",
		"location":    hetznerLocation(req.Region),
		"user_data":   req.CloudInit,
		"labels":      map[string]string{"managed_by": "gameforge", "method": "a"},
	}
	var out struct {
		Server struct {
			ID        int64 `json:"id"`
			PublicNet struct {
				IPv4 struct {
					IP string `json:"ip"`
				} `json:"ipv4"`
			} `json:"public_net"`
		} `json:"server"`
	}
	if err := doProviderJSON(ctx, p.client, http.MethodPost, "https://api.hetzner.cloud/v1/servers", "Bearer "+p.apiKey, payload, &out); err != nil {
		return ProvisionResult{}, err
	}
	extID := strconv.FormatInt(out.Server.ID, 10)
	return ProvisionResult{
		ExternalID: extID,
		IPv4:       out.Server.PublicNet.IPv4.IP,
		Hostname:   fmt.Sprintf("%s-%s.gameforge.cloud", req.Region, extID),
		Mode:       "live",
	}, nil
}

func (p *hetznerProvider) Destroy(ctx context.Context, externalID string) error {
	return doProviderJSON(ctx, p.client, http.MethodDelete, "https://api.hetzner.cloud/v1/servers/"+externalID, "Bearer "+p.apiKey, nil, nil)
}

func (p *hetznerProvider) PowerAction(ctx context.Context, externalID string, action string) error {
	var ep string
	switch action {
	case "start":
		ep = "poweron"
	case "stop":
		ep = "shutdown"
	case "reboot":
		ep = "reboot"
	default:
		return fmt.Errorf("unsupported action: %s", action)
	}
	return doProviderJSON(ctx, p.client, http.MethodPost, "https://api.hetzner.cloud/v1/servers/"+externalID+"/actions/"+ep, "Bearer "+p.apiKey, nil, nil)
}

// ---------------- DigitalOcean v2 Provider ----------------

type digitalOceanProvider struct {
	apiKey string
	client *http.Client
}

func (p *digitalOceanProvider) Name() string { return "digitalocean" }
func (p *digitalOceanProvider) IsLive() bool { return true }

func doRegion(region string) string {
	switch strings.ToLower(region) {
	case "nrt", "sgp":
		return "sgp1"
	case "lax":
		return "sfo3"
	default:
		return "fra1"
	}
}

func (p *digitalOceanProvider) Provision(ctx context.Context, req ProvisionRequest) (ProvisionResult, error) {
	payload := map[string]any{
		"name":      fmt.Sprintf("gf-%s", uuid.NewString()[:8]),
		"region":    doRegion(req.Region),
		"size":      req.PlanCode,
		"image":     "ubuntu-24-04-x64",
		"user_data": req.CloudInit,
		"tags":      []string{"gameforge", "method-a"},
	}
	var out struct {
		Droplet struct {
			ID       int64 `json:"id"`
			Networks struct {
				V4 []struct {
					IPAddress string `json:"ip_address"`
					Type      string `json:"type"`
				} `json:"v4"`
			} `json:"networks"`
		} `json:"droplet"`
	}
	if err := doProviderJSON(ctx, p.client, http.MethodPost, "https://api.digitalocean.com/v2/droplets", "Bearer "+p.apiKey, payload, &out); err != nil {
		return ProvisionResult{}, err
	}
	ip := ""
	for _, n := range out.Droplet.Networks.V4 {
		if n.Type == "public" {
			ip = n.IPAddress
			break
		}
	}
	extID := strconv.FormatInt(out.Droplet.ID, 10)
	return ProvisionResult{
		ExternalID: extID,
		IPv4:       ip,
		Hostname:   fmt.Sprintf("%s-%s.gameforge.cloud", req.Region, extID),
		Mode:       "live",
	}, nil
}

func (p *digitalOceanProvider) Destroy(ctx context.Context, externalID string) error {
	return doProviderJSON(ctx, p.client, http.MethodDelete, "https://api.digitalocean.com/v2/droplets/"+externalID, "Bearer "+p.apiKey, nil, nil)
}

func (p *digitalOceanProvider) PowerAction(ctx context.Context, externalID string, action string) error {
	var actionType string
	switch action {
	case "start":
		actionType = "power_on"
	case "stop":
		actionType = "shutdown"
	case "reboot":
		actionType = "reboot"
	default:
		return fmt.Errorf("unsupported action: %s", action)
	}
	payload := map[string]any{"type": actionType}
	return doProviderJSON(ctx, p.client, http.MethodPost, "https://api.digitalocean.com/v2/droplets/"+externalID+"/actions", "Bearer "+p.apiKey, payload, nil)
}

func doProviderJSON(ctx context.Context, client *http.Client, method, url, authHeader string, body any, dst any) error {
	var r io.Reader
	if body != nil {
		buf, err := json.Marshal(body)
		if err != nil {
			return err
		}
		r = bytes.NewReader(buf)
	}
	req, err := http.NewRequestWithContext(ctx, method, url, r)
	if err != nil {
		return err
	}
	if authHeader != "" {
		req.Header.Set("Authorization", authHeader)
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 300 {
		raw, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return fmt.Errorf("vps provider HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(raw)))
	}
	if dst != nil && resp.StatusCode != http.StatusNoContent {
		if err := json.NewDecoder(resp.Body).Decode(dst); err != nil {
			return err
		}
	}
	return nil
}
