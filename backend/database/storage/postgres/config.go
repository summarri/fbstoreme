package postgres

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/gtsteffaniak/filebrowser/backend/common/settings"
)

type settingsBackend struct {
	pool *pgxpool.Pool
}

func (b *settingsBackend) Get() (*settings.Settings, error) {
	raw, err := b.getKey("settings")
	if err != nil {
		return nil, err
	}
	s := &settings.Settings{}
	if err := json.Unmarshal(raw, s); err != nil {
		return nil, fmt.Errorf("unmarshal settings: %w", err)
	}
	return s, nil
}

func (b *settingsBackend) Save(s *settings.Settings) error {
	data, err := json.Marshal(s)
	if err != nil {
		return err
	}
	return b.setKey("settings", data)
}

func (b *settingsBackend) GetServer() (*settings.Server, error) {
	raw, err := b.getKey("server")
	if err != nil {
		// return defaults matching BoltDB behaviour
		return &settings.Server{Port: 80, NumImageProcessors: 1}, nil
	}
	srv := &settings.Server{Port: 80, NumImageProcessors: 1}
	if err := json.Unmarshal(raw, srv); err != nil {
		return nil, fmt.Errorf("unmarshal server: %w", err)
	}
	return srv, nil
}

func (b *settingsBackend) SaveServer(srv *settings.Server) error {
	data, err := json.Marshal(srv)
	if err != nil {
		return err
	}
	return b.setKey("server", data)
}

func (b *settingsBackend) getKey(key string) ([]byte, error) {
	ctx := context.Background()
	var raw []byte
	err := b.pool.QueryRow(ctx,
		`SELECT value FROM config WHERE key = $1`, key).Scan(&raw)
	if err == pgx.ErrNoRows {
		return nil, fmt.Errorf("key not found: %s", key)
	}
	return raw, err
}

func (b *settingsBackend) setKey(key string, data []byte) error {
	ctx := context.Background()
	_, err := b.pool.Exec(ctx,
		`INSERT INTO config (key, value) VALUES ($1, $2)
		 ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value`,
		key, data)
	return err
}
