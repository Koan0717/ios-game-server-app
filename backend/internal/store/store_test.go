package store

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/auth"
	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

func openTestStore(t *testing.T, dir string) *Store {
	t.Helper()
	st, err := Open(Options{
		DataDir:     dir,
		Port:        "8080",
		PublicHost:  "127.0.0.1",
		RuntimeMode: "mock",
	})
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	return st
}

// A user created before a restart must still authenticate after a reload,
// i.e. the password hash survives the state.json round trip.
func TestPasswordHashSurvivesReload(t *testing.T) {
	dir := t.TempDir()
	authSvc := auth.NewService("test-secret")

	st := openTestStore(t, dir)
	hash, err := authSvc.HashPassword("s3cret-pass")
	if err != nil {
		t.Fatalf("hash: %v", err)
	}
	if _, err := st.CreateUser(models.User{
		Email:        "Alice@Example.com",
		DisplayName:  "Alice",
		PasswordHash: hash,
		CreatedAt:    time.Now().UTC(),
	}); err != nil {
		t.Fatalf("create user: %v", err)
	}

	// Simulate a restart: open a fresh store from the same DATA_DIR.
	st2 := openTestStore(t, dir)
	u, err := st2.GetUserByEmail("alice@example.com")
	if err != nil {
		t.Fatalf("user missing after reload: %v", err)
	}
	if u.PasswordHash == "" {
		t.Fatal("password hash was lost on reload")
	}
	if !authSvc.CheckPassword(u.PasswordHash, "s3cret-pass") {
		t.Fatal("correct password rejected after reload")
	}
	if authSvc.CheckPassword(u.PasswordHash, "wrong-pass") {
		t.Fatal("wrong password accepted after reload")
	}
}

// The hash must be stored on disk but must never be emitted by models.User's
// JSON encoding (API responses).
func TestPasswordHashNotInAPIJSON(t *testing.T) {
	b, err := json.Marshal(models.User{ID: "usr_x", Email: "a@b.c", PasswordHash: "$2a$10$secret"})
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(b), "secret") || strings.Contains(string(b), "passwordHash") {
		t.Fatalf("password hash leaked into API JSON: %s", b)
	}
}

// state.json must contain the hash, so the on-disk value is what makes login work.
func TestPasswordHashWrittenToStateFile(t *testing.T) {
	dir := t.TempDir()
	st := openTestStore(t, dir)
	raw, err := os.ReadFile(filepath.Join(dir, "state.json"))
	if err != nil {
		t.Fatalf("read state: %v", err)
	}
	var disk struct {
		Users map[string]struct {
			PasswordHash string `json:"passwordHash"`
		} `json:"users"`
	}
	if err := json.Unmarshal(raw, &disk); err != nil {
		t.Fatalf("decode state: %v", err)
	}
	u, ok := disk.Users["usr_demo"]
	if !ok || u.PasswordHash == "" {
		t.Fatal("demo user hash not persisted to state.json")
	}
	_ = st
}

// A demo user saved by the old build (no hash on disk) is repaired on startup.
func TestLegacyDemoUserWithoutHashIsRepaired(t *testing.T) {
	dir := t.TempDir()
	legacy := `{"users":{"usr_demo":{"id":"usr_demo","email":"demo@gameforge.app","displayName":"Demo","createdAt":"2026-01-01T00:00:00Z"}},"hosts":{},"servers":{},"backups":{}}`
	if err := os.WriteFile(filepath.Join(dir, "state.json"), []byte(legacy), 0o600); err != nil {
		t.Fatal(err)
	}
	st := openTestStore(t, dir)
	u, err := st.GetUserByEmail(DemoEmail)
	if err != nil {
		t.Fatalf("demo user missing: %v", err)
	}
	authSvc := auth.NewService("test-secret")
	if !authSvc.CheckPassword(u.PasswordHash, DemoPass) {
		t.Fatal("legacy demo user did not get a working password hash")
	}
	// And the repaired hash must persist across another restart.
	st2 := openTestStore(t, dir)
	u2, _ := st2.GetUserByEmail(DemoEmail)
	if !authSvc.CheckPassword(u2.PasswordHash, DemoPass) {
		t.Fatal("repaired demo hash was not persisted")
	}
}
