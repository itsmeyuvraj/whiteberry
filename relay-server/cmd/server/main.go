package main

import (
	"context"
	"flag"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"bbmsilicon/relay/internal/hub"
	"bbmsilicon/relay/internal/store"
)

func main() {
	addr := flag.String("addr", envOrDefault("BBM_RELAY_ADDR", ":8443"), "listen address")
	dataDir := flag.String("data-dir", envOrDefault("BBM_RELAY_DATA_DIR", "./data"), "persistent storage directory")
	allowRotation := flag.Bool("allow-key-rotation", os.Getenv("BBM_ALLOW_KEY_ROTATION") == "true", "allow explicit Ed25519 key rotation for an existing PIN")
	tlsCert := flag.String("tls-cert", os.Getenv("BBM_TLS_CERT"), "optional TLS certificate PEM path")
	tlsKey := flag.String("tls-key", os.Getenv("BBM_TLS_KEY"), "optional TLS private key PEM path")
	flag.Parse()

	logger := log.New(os.Stdout, "[bbm-relay] ", log.LstdFlags|log.Lmsgprefix)

	st, err := store.New(*dataDir, *allowRotation)
	if err != nil {
		logger.Fatalf("failed to initialize store: %v", err)
	}
	h := hub.New(st, logger)

	srv := &http.Server{
		Addr:              *addr,
		Handler:           h.ServeHTTP(),
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		sigCh := make(chan os.Signal, 1)
		signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
		<-sigCh
		logger.Println("shutting down gracefully...")
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = srv.Shutdown(ctx)
	}()

	logger.Printf("BBM Silicon Relay listening on %s (data=%s, key_rotation=%v)", *addr, *dataDir, *allowRotation)
	if *tlsCert != "" && *tlsKey != "" {
		if err := srv.ListenAndServeTLS(*tlsCert, *tlsKey); err != nil && err != http.ErrServerClosed {
			logger.Fatalf("server failed: %v", err)
		}
		return
	}
	if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		logger.Fatalf("server failed: %v", err)
	}
}

func envOrDefault(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
