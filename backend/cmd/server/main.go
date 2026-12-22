package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/api"
	"github.com/koan0717/ios-game-server-app/backend/internal/auth"
	"github.com/koan0717/ios-game-server-app/backend/internal/config"
	"github.com/koan0717/ios-game-server-app/backend/internal/monitor"
	"github.com/koan0717/ios-game-server-app/backend/internal/runtime"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
)

func main() {
	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("load config: %v", err)
	}

	mgr := runtime.NewManager(cfg.RuntimeMode, cfg.DockerSock, cfg.DataDir)
	log.Printf("GameForge backend v%s starting (runtime=%s, dockerAvailable=%v, dataDir=%s)",
		config.AppVersion, mgr.ContainerMode(), mgr.DockerAvailable(), cfg.DataDir)
	if cfg.WebDir != "" {
		log.Printf("serving static web UI from %s", cfg.WebDir)
	}

	st, err := store.Open(store.Options{
		DataDir:           cfg.DataDir,
		Port:              cfg.Port,
		PublicHost:        cfg.PublicHost,
		DockerAvailable:   mgr.DockerAvailable(),
		RuntimeMode:       mgr.ContainerMode(),
		SeedSampleServers: cfg.SeedSampleServers,
	})
	if err != nil {
		log.Fatalf("open store: %v", err)
	}

	if n := runtime.RestoreServers(context.Background(), st, mgr); n > 0 {
		log.Printf("restored runtime state for %d server(s)", n)
	}

	authSvc := auth.NewService(cfg.JWTSecret)
	mon := monitor.New(st, mgr, monitor.DefaultInterval)
	mon.Start()
	defer mon.Stop()

	apiServer := api.NewServer(cfg, st, authSvc, mgr, mon)
	httpServer := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           apiServer,
		ReadHeaderTimeout: 10 * time.Second,
	}

	errCh := make(chan error, 1)
	go func() {
		log.Printf("listening on http://0.0.0.0:%s", cfg.Port)
		if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
		close(errCh)
	}()

	sigCtx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	select {
	case <-sigCtx.Done():
		log.Println("shutting down gracefully...")
	case err := <-errCh:
		if err != nil {
			log.Fatalf("server error: %v", err)
		}
	}

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := httpServer.Shutdown(shutdownCtx); err != nil {
		log.Printf("graceful shutdown error: %v", err)
	}
	apiServer.Close()
	mon.Stop()
	log.Println("GameForge backend stopped.")
}
