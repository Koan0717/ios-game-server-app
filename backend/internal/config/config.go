package config

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const AppVersion = "1.0.0"

// Config holds runtime configuration for the GameForge backend server.
type Config struct {
	Port                string
	DataDir             string
	JWTSecret           string
	RuntimeMode         string // "auto" | "docker" | "mock" | "native"
	PublicHost          string
	PublicScheme        string // "http" | "https"
	TunnelPortMin       int
	TunnelPortMax       int
	DockerSock          string
	SeedSampleServers   bool
	WebDir              string
	CloudVPSEnabled     bool   // unreleased paid VPS feature (CLOUD_VPS_ENABLED), default false
	VPSProvider         string // "simulated" | "vultr" | "hetzner" | "digitalocean"
	VPSAPIKey           string
	StripeSecretKey     string
	StripeWebhookSecret string
	VPSMarginPercent    int
	VPSFxUsdJpy         float64
}

// Load reads configuration from environment variables with safe defaults and
// ensures required data directories exist.
func Load() (*Config, error) {
	port := envOrDefault("PORT", "8080")
	dataDir := envOrDefault("DATA_DIR", "./data")
	runtimeMode := strings.ToLower(envOrDefault("RUNTIME_MODE", "auto"))
	switch runtimeMode {
	case "auto", "docker", "mock", "native":
	default:
		return nil, fmt.Errorf("invalid RUNTIME_MODE %q: must be auto, docker, mock, or native", runtimeMode)
	}

	publicHost := envOrDefault("PUBLIC_HOST", "127.0.0.1")
	publicScheme := strings.ToLower(envOrDefault("PUBLIC_SCHEME", "http"))
	if publicScheme != "http" && publicScheme != "https" {
		publicScheme = "http"
	}
	tunnelPortMin, _ := strconv.Atoi(envOrDefault("TUNNEL_PORT_MIN", "0"))
	tunnelPortMax, _ := strconv.Atoi(envOrDefault("TUNNEL_PORT_MAX", "0"))
	dockerSock := envOrDefault("DOCKER_SOCK", "/var/run/docker.sock")
	seedSamples, _ := strconv.ParseBool(envOrDefault("SEED_SAMPLE_SERVERS", "false"))
	webDir := strings.TrimSpace(os.Getenv("WEB_DIR"))

	cloudVPSEnabled, _ := strconv.ParseBool(envOrDefault("CLOUD_VPS_ENABLED", "false"))
	vpsProvider := strings.ToLower(envOrDefault("VPS_PROVIDER", "simulated"))
	switch vpsProvider {
	case "simulated", "vultr", "hetzner", "digitalocean":
	default:
		vpsProvider = "simulated"
	}
	vpsAPIKey := strings.TrimSpace(os.Getenv("VPS_API_KEY"))
	if vpsAPIKey == "" {
		switch vpsProvider {
		case "vultr":
			vpsAPIKey = strings.TrimSpace(os.Getenv("VULTR_API_KEY"))
		case "hetzner":
			vpsAPIKey = strings.TrimSpace(os.Getenv("HETZNER_API_TOKEN"))
		case "digitalocean":
			vpsAPIKey = strings.TrimSpace(os.Getenv("DIGITALOCEAN_TOKEN"))
		}
	}
	stripeSecretKey := strings.TrimSpace(os.Getenv("STRIPE_SECRET_KEY"))
	stripeWebhookSecret := strings.TrimSpace(os.Getenv("STRIPE_WEBHOOK_SECRET"))
	vpsMarginPercent, err := strconv.Atoi(envOrDefault("VPS_MARGIN_PERCENT", "35"))
	if err != nil || vpsMarginPercent < 0 {
		vpsMarginPercent = 35
	}
	vpsFxUsdJpy, err := strconv.ParseFloat(envOrDefault("VPS_FX_USD_JPY", "155"), 64)
	if err != nil || vpsFxUsdJpy <= 0 {
		vpsFxUsdJpy = 155
	}

	for _, dir := range []string{
		dataDir,
		filepath.Join(dataDir, "servers"),
		filepath.Join(dataDir, "backups"),
	} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return nil, fmt.Errorf("create directory %s: %w", dir, err)
		}
	}

	jwtSecret := os.Getenv("JWT_SECRET")
	if jwtSecret == "" {
		secret, err := loadOrCreateSecret(filepath.Join(dataDir, "jwt.secret"))
		if err != nil {
			return nil, err
		}
		jwtSecret = secret
	}

	return &Config{
		Port:                port,
		DataDir:             dataDir,
		JWTSecret:           jwtSecret,
		RuntimeMode:         runtimeMode,
		PublicHost:          publicHost,
		PublicScheme:        publicScheme,
		TunnelPortMin:       tunnelPortMin,
		TunnelPortMax:       tunnelPortMax,
		DockerSock:          dockerSock,
		SeedSampleServers:   seedSamples,
		WebDir:              webDir,
		CloudVPSEnabled:     cloudVPSEnabled,
		VPSProvider:         vpsProvider,
		VPSAPIKey:           vpsAPIKey,
		StripeSecretKey:     stripeSecretKey,
		StripeWebhookSecret: stripeWebhookSecret,
		VPSMarginPercent:    vpsMarginPercent,
		VPSFxUsdJpy:         vpsFxUsdJpy,
	}, nil
}

func envOrDefault(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func loadOrCreateSecret(path string) (string, error) {
	if raw, err := os.ReadFile(path); err == nil {
		if s := strings.TrimSpace(string(raw)); len(s) >= 32 {
			return s, nil
		}
	}
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", fmt.Errorf("generate jwt secret: %w", err)
	}
	secret := hex.EncodeToString(buf)
	if err := os.WriteFile(path, []byte(secret+"\n"), 0o600); err != nil {
		return "", fmt.Errorf("persist jwt secret: %w", err)
	}
	return secret, nil
}
