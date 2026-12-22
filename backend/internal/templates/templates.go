package templates

import "github.com/koan0717/ios-game-server-app/backend/internal/models"

// All returns deep copies of all 8 built-in GameForge server templates.
func All() []models.GameTemplate {
	base := []models.GameTemplate{
		{
			ID:                  "minecraft-java",
			Name:                "Minecraft Java Edition",
			Category:            "sandbox",
			Description:         "Java Edition dedicated server supporting Paper, Vanilla, Forge, NeoForge, Fabric, Purpur, Spigot, and Quilt with selectable Java version (8/11/17/21).",
			IconKey:             "minecraft_java",
			DockerImage:         "itzg/minecraft-server",
			DefaultTag:          "java21",
			DefaultPort:         25565,
			Protocol:            "tcp",
			MinMemoryMb:         1024,
			RecommendedMemoryMb: 4096,
			DefaultMaxPlayers:   20,
			SupportsRcon:        true,
			SupportsWhitelist:   true,
			ConfigFields: []models.ConfigFieldSpec{
				{Key: "TYPE", Label: "Server Type", Type: "select", DefaultValue: "PAPER", Options: []string{"PAPER", "VANILLA", "FORGE", "NEOFORGE", "FABRIC", "PURPUR", "SPIGOT", "QUILT"}, Description: "Minecraft server or MOD loader flavor"},
				{Key: "VERSION", Label: "Game Version", Type: "string", DefaultValue: "1.21.4", Description: "Target Minecraft version (e.g. 1.21.4, 1.20.1, 1.12.2, or LATEST)"},
				{Key: "JAVA_VERSION", Label: "Java Version", Type: "select", DefaultValue: "21", Options: []string{"21", "17", "11", "8"}, Description: "JVM major version matching Minecraft version"},
				{Key: "MOD_LOADER_VERSION", Label: "MOD Loader Version (Forge / NeoForge / Fabric)", Type: "string", DefaultValue: "", Description: "Optional specific Forge/NeoForge/Fabric loader version"},
				{Key: "MODRINTH_PROJECTS", Label: "Modrinth Mods (comma-separated slugs)", Type: "string", DefaultValue: "", Description: "Optional Modrinth project slugs to auto-install"},
				{Key: "MEMORY_MIN_MB", Label: "Initial RAM -Xms (MB)", Type: "int", DefaultValue: 2048, Description: "Minimum JVM heap memory in MB"},
				{Key: "USE_AIKAR_FLAGS", Label: "Use Aikar G1GC Flags", Type: "bool", DefaultValue: true, Description: "Enable optimized G1GC flags for Minecraft servers"},
				{Key: "DIFFICULTY", Label: "Difficulty", Type: "select", DefaultValue: "normal", Options: []string{"peaceful", "easy", "normal", "hard"}, Description: "World combat difficulty"},
				{Key: "MODE", Label: "Game Mode", Type: "select", DefaultValue: "survival", Options: []string{"survival", "creative", "adventure", "spectator"}, Description: "Default player game mode"},
				{Key: "VIEW_DISTANCE", Label: "View Distance", Type: "int", DefaultValue: 10, Description: "Chunk render distance sent to players"},
				{Key: "ONLINE_MODE", Label: "Online Mode", Type: "bool", DefaultValue: true, Description: "Verify player accounts with Mojang/Microsoft"},
				{Key: "MOTD", Label: "MOTD", Type: "string", DefaultValue: "A GameForge Minecraft Server", Description: "Message displayed in the multiplayer server list"},
			},
			DefaultEnv: map[string]string{
				"EULA":            "TRUE",
				"TYPE":            "PAPER",
				"VERSION":         "1.21.4",
				"JAVA_VERSION":    "21",
				"MEMORY_MIN_MB":   "2048",
				"USE_AIKAR_FLAGS": "true",
				"DIFFICULTY":      "normal",
				"MODE":            "survival",
				"VIEW_DISTANCE":   "10",
				"ONLINE_MODE":     "TRUE",
				"ENABLE_RCON":     "true",
			},
			DefaultProperties: map[string]string{
				"motd":                "A GameForge Minecraft Server",
				"gamemode":            "survival",
				"difficulty":          "normal",
				"pvp":                 "true",
				"view-distance":       "10",
				"max-players":         "20",
				"white-list":          "false",
				"allow-flight":        "false",
				"spawn-protection":    "16",
				"online-mode":         "true",
				"enable-command-block": "false",
			},
		},
		{
			ID:                  "minecraft-bedrock",
			Name:                "Minecraft Bedrock Edition",
			Category:            "sandbox",
			Description:         "Cross-play Bedrock dedicated server for iOS, Android, Windows, and consoles.",
			IconKey:             "minecraft_bedrock",
			DockerImage:         "itzg/minecraft-bedrock-server",
			DefaultTag:          "latest",
			DefaultPort:         19132,
			Protocol:            "udp",
			MinMemoryMb:         1024,
			RecommendedMemoryMb: 2048,
			DefaultMaxPlayers:   10,
			SupportsRcon:        false,
			SupportsWhitelist:   true,
			ConfigFields: []models.ConfigFieldSpec{
				{Key: "VERSION", Label: "Version", Type: "string", DefaultValue: "LATEST", Description: "Bedrock dedicated server version"},
				{Key: "GAMEMODE", Label: "Game Mode", Type: "select", DefaultValue: "survival", Options: []string{"survival", "creative", "adventure"}, Description: "Default game mode"},
				{Key: "DIFFICULTY", Label: "Difficulty", Type: "select", DefaultValue: "normal", Options: []string{"peaceful", "easy", "normal", "hard"}, Description: "World difficulty"},
				{Key: "ALLOW_CHEATS", Label: "Allow Cheats", Type: "bool", DefaultValue: false, Description: "Enable operator cheat commands"},
				{Key: "VIEW_DISTANCE", Label: "View Distance", Type: "int", DefaultValue: 16, Description: "Max chunk view distance"},
			},
			DefaultEnv: map[string]string{
				"EULA":          "TRUE",
				"VERSION":       "LATEST",
				"GAMEMODE":      "survival",
				"DIFFICULTY":    "normal",
				"ALLOW_CHEATS":  "false",
				"VIEW_DISTANCE": "16",
			},
			DefaultProperties: map[string]string{
				"server-name":   "GameForge Bedrock",
				"gamemode":      "survival",
				"difficulty":    "normal",
				"allow-cheats":  "false",
				"max-players":   "10",
				"online-mode":   "true",
				"allow-list":    "false",
				"view-distance": "16",
				"tick-distance": "4",
			},
		},
		{
			ID:                  "palworld",
			Name:                "Palworld Dedicated",
			Category:            "survival",
			Description:         "Co-op creature-catching survival server with configurable rates, raids, and RCON support.",
			IconKey:             "palworld",
			DockerImage:         "thijsvanloef/palworld-server-docker",
			DefaultTag:          "latest",
			DefaultPort:         8211,
			Protocol:            "udp",
			MinMemoryMb:         4096,
			RecommendedMemoryMb: 12288,
			DefaultMaxPlayers:   32,
			SupportsRcon:        true,
			SupportsWhitelist:   false,
			ConfigFields: []models.ConfigFieldSpec{
				{Key: "SERVER_NAME", Label: "Server Name", Type: "string", DefaultValue: "GameForge Palworld", Description: "Name shown in community server browser"},
				{Key: "SERVER_DESCRIPTION", Label: "Description", Type: "string", DefaultValue: "Managed by GameForge", Description: "Server browser description"},
				{Key: "COMMUNITY", Label: "Public Community Listing", Type: "bool", DefaultValue: false, Description: "List server publicly in the community browser"},
				{Key: "MULTITHREADING", Label: "Multithreading", Type: "bool", DefaultValue: true, Description: "Enable multi-threaded CPU optimizations"},
				{Key: "EXP_RATE", Label: "EXP Rate", Type: "string", DefaultValue: "1.0", Description: "Experience multiplier"},
			},
			DefaultEnv: map[string]string{
				"PORT":               "8211",
				"PLAYERS":            "32",
				"SERVER_NAME":        "GameForge Palworld",
				"SERVER_DESCRIPTION": "Managed by GameForge",
				"MULTITHREADING":     "true",
				"RCON_ENABLED":       "true",
				"RCON_PORT":          "25575",
			},
			DefaultProperties: map[string]string{
				"Difficulty":          "None",
				"DayTimeSpeedRate":    "1.000000",
				"NightTimeSpeedRate":  "1.000000",
				"ExpRate":             "1.000000",
				"PalCaptureRate":      "1.000000",
				"bEnableInvaderEnemy": "True",
			},
		},
		{
			ID:                  "terraria",
			Name:                "Terraria",
			Category:            "sandbox",
			Description:         "2D sandbox adventure dedicated server supporting automatic world generation and passwords.",
			IconKey:             "terraria",
			DockerImage:         "ryshe/terraria",
			DefaultTag:          "latest",
			DefaultPort:         7777,
			Protocol:            "tcp",
			MinMemoryMb:         512,
			RecommendedMemoryMb: 2048,
			DefaultMaxPlayers:   8,
			SupportsRcon:        false,
			SupportsWhitelist:   false,
			ConfigFields: []models.ConfigFieldSpec{
				{Key: "worldname", Label: "World Name", Type: "string", DefaultValue: "GameForgeWorld", Description: "Name of the generated or loaded world"},
				{Key: "autocreate", Label: "World Size", Type: "select", DefaultValue: "2", Options: []string{"1", "2", "3"}, Description: "1=Small, 2=Medium, 3=Large"},
				{Key: "difficulty", Label: "Difficulty", Type: "select", DefaultValue: "0", Options: []string{"0", "1", "2", "3"}, Description: "0=Classic, 1=Expert, 2=Master, 3=Journey"},
				{Key: "password", Label: "Server Password", Type: "string", DefaultValue: "", Description: "Optional join password"},
			},
			DefaultEnv: map[string]string{
				"world": "/root/.local/share/Terraria/Worlds/GameForgeWorld.wld",
			},
			DefaultProperties: map[string]string{
				"worldname":  "GameForgeWorld",
				"autocreate": "2",
				"difficulty": "0",
				"maxplayers": "8",
				"port":       "7777",
				"secure":     "1",
			},
		},
		{
			ID:                  "valheim",
			Name:                "Valheim",
			Category:            "survival",
			Description:         "Norse co-op survival dedicated server with crossplay support and scheduled world saves.",
			IconKey:             "valheim",
			DockerImage:         "lloesche/valheim-server",
			DefaultTag:          "latest",
			DefaultPort:         2456,
			Protocol:            "udp",
			MinMemoryMb:         2048,
			RecommendedMemoryMb: 4096,
			DefaultMaxPlayers:   10,
			SupportsRcon:        false,
			SupportsWhitelist:   true,
			ConfigFields: []models.ConfigFieldSpec{
				{Key: "SERVER_NAME", Label: "Server Name", Type: "string", DefaultValue: "GameForge Valheim", Description: "Visible server name"},
				{Key: "WORLD_NAME", Label: "World Name", Type: "string", DefaultValue: "Midgard", Description: "World save identifier"},
				{Key: "SERVER_PASS", Label: "Server Password", Type: "string", DefaultValue: "valheim123", Description: "Minimum 5 characters"},
				{Key: "SERVER_PUBLIC", Label: "Public Server", Type: "bool", DefaultValue: false, Description: "Publish in Valheim server browser"},
				{Key: "CROSSPLAY", Label: "Crossplay", Type: "bool", DefaultValue: true, Description: "Enable PlayFab crossplay across PC and consoles"},
			},
			DefaultEnv: map[string]string{
				"SERVER_NAME":   "GameForge Valheim",
				"WORLD_NAME":    "Midgard",
				"SERVER_PASS":   "valheim123",
				"SERVER_PUBLIC": "false",
				"CROSSPLAY":     "true",
			},
			DefaultProperties: map[string]string{
				"world":     "Midgard",
				"public":    "false",
				"crossplay": "true",
			},
		},
		{
			ID:                  "factorio",
			Name:                "Factorio",
			Category:            "factory",
			Description:         "Headless Factorio multiplayer server for massive automated factories and Space Age saves.",
			IconKey:             "factorio",
			DockerImage:         "factoriotools/factorio",
			DefaultTag:          "stable",
			DefaultPort:         34197,
			Protocol:            "udp",
			MinMemoryMb:         1024,
			RecommendedMemoryMb: 4096,
			DefaultMaxPlayers:   16,
			SupportsRcon:        true,
			SupportsWhitelist:   true,
			ConfigFields: []models.ConfigFieldSpec{
				{Key: "SAVE_NAME", Label: "Save Name", Type: "string", DefaultValue: "factory", Description: "Save file name inside /factorio/saves"},
				{Key: "LOAD_LATEST_SAVE", Label: "Load Latest Save", Type: "bool", DefaultValue: true, Description: "Automatically resume the newest autosave"},
				{Key: "GENERATE_NEW_SAVE", Label: "Generate New Save", Type: "bool", DefaultValue: false, Description: "Create a fresh map on first boot"},
				{Key: "AUTOSAVE_INTERVAL", Label: "Autosave Interval (min)", Type: "int", DefaultValue: 5, Description: "Minutes between automatic saves"},
				{Key: "PUBLIC", Label: "Public Listing", Type: "bool", DefaultValue: false, Description: "Advertise on Factorio matchmaking server"},
			},
			DefaultEnv: map[string]string{
				"SAVE_NAME":         "factory",
				"LOAD_LATEST_SAVE":  "true",
				"GENERATE_NEW_SAVE": "false",
				"DLC_SPACE_AGE":     "false",
			},
			DefaultProperties: map[string]string{
				"name":                "GameForge Factory",
				"description":         "Automated multiplayer factory",
				"max_players":         "16",
				"autosave_interval":   "5",
				"autosave_slots":      "5",
				"require_user_verification": "true",
			},
		},
		{
			ID:                  "custom-docker",
			Name:                "Custom Docker Container",
			Category:            "custom",
			Description:         "Deploy any custom game server or utility image with bespoke tag, ports, env vars, volumes, and startup command.",
			IconKey:             "custom_docker",
			DockerImage:         "",
			DefaultTag:          "latest",
			DefaultPort:         8000,
			Protocol:            "tcp+udp",
			MinMemoryMb:         256,
			RecommendedMemoryMb: 2048,
			DefaultMaxPlayers:   16,
			SupportsRcon:        false,
			SupportsWhitelist:   false,
			ConfigFields: []models.ConfigFieldSpec{
				{Key: "dockerImage", Label: "Docker Image", Type: "string", DefaultValue: "", Description: "Container image repository (e.g. ghcr.io/org/server)"},
				{Key: "dockerTag", Label: "Image Tag", Type: "string", DefaultValue: "latest", Description: "Image version tag"},
				{Key: "startupCommand", Label: "Startup Command", Type: "string", DefaultValue: "", Description: "Optional override command passed to container"},
				{Key: "protocol", Label: "Port Protocol", Type: "select", DefaultValue: "tcp+udp", Options: []string{"tcp", "udp", "tcp+udp"}, Description: "Exposed transport protocol"},
			},
			DefaultEnv:        map[string]string{},
			DefaultProperties: map[string]string{},
		},
		{
			ID:                  "lan-room",
			Name:                "LAN Multiplayer Room",
			Category:            "lan",
			Description:         "Built-in zero-Docker WebSocket/HTTP party lobby with 6-character room codes, ready checks, and live chat.",
			IconKey:             "lan_room",
			DockerImage:         "builtin/lan-room",
			DefaultTag:          "builtin",
			DefaultPort:         8080,
			Protocol:            "ws",
			MinMemoryMb:         64,
			RecommendedMemoryMb: 128,
			DefaultMaxPlayers:   12,
			SupportsRcon:        false,
			SupportsWhitelist:   false,
			ConfigFields: []models.ConfigFieldSpec{
				{Key: "lobbyTitle", Label: "Lobby Title", Type: "string", DefaultValue: "GameForge Party Room", Description: "Friendly title shown to joining players"},
				{Key: "autoStartWhenReady", Label: "Auto-Start When All Ready", Type: "bool", DefaultValue: false, Description: "Automatically start session when all players are ready"},
				{Key: "allowSpectators", Label: "Allow Spectators", Type: "bool", DefaultValue: true, Description: "Allow guests to join mid-session"},
			},
			DefaultEnv: map[string]string{},
			DefaultProperties: map[string]string{
				"lobbyTitle":         "GameForge Party Room",
				"autoStartWhenReady": "false",
				"allowSpectators":    "true",
			},
		},
	}

	out := make([]models.GameTemplate, len(base))
	for i, tpl := range base {
		out[i] = cloneTemplate(tpl)
	}
	return out
}

// Find returns the template matching id and true if found.
func Find(id string) (models.GameTemplate, bool) {
	for _, tpl := range All() {
		if tpl.ID == id {
			return tpl, true
		}
	}
	return models.GameTemplate{}, false
}

func cloneTemplate(t models.GameTemplate) models.GameTemplate {
	fields := make([]models.ConfigFieldSpec, len(t.ConfigFields))
	for i, f := range t.ConfigFields {
		fc := f
		if f.Options != nil {
			fc.Options = make([]string, len(f.Options))
			copy(fc.Options, f.Options)
		}
		fields[i] = fc
	}
	t.ConfigFields = fields

	env := make(map[string]string, len(t.DefaultEnv))
	for k, v := range t.DefaultEnv {
		env[k] = v
	}
	t.DefaultEnv = env

	props := make(map[string]string, len(t.DefaultProperties))
	for k, v := range t.DefaultProperties {
		props[k] = v
	}
	t.DefaultProperties = props
	return t
}
