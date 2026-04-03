package postgres

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/gtsteffaniak/filebrowser/backend/auth"
	"github.com/gtsteffaniak/filebrowser/backend/common/errors"
)

type authBackend struct {
	pool *pgxpool.Pool
}

func (b *authBackend) Get(t string) (auth.Auther, error) {
	ctx := context.Background()
	var raw []byte
	err := b.pool.QueryRow(ctx,
		`SELECT value FROM config WHERE key = $1`, "auth_"+t).Scan(&raw)
	if err != nil {
		if err == pgx.ErrNoRows {
			return nil, errors.ErrNotExist
		}
		return nil, err
	}

	var auther auth.Auther
	switch t {
	case "password":
		auther = &auth.JSONAuth{}
	case "proxy":
		auther = &auth.ProxyAuth{}
	case "noauth":
		auther = &auth.NoAuth{}
	default:
		return nil, errors.ErrInvalidAuthMethod
	}
	if err := json.Unmarshal(raw, auther); err != nil {
		return nil, fmt.Errorf("unmarshal auth %s: %w", t, err)
	}
	return auther, nil
}

func (b *authBackend) Save(a auth.Auther) error {
	ctx := context.Background()
	data, err := json.Marshal(a)
	if err != nil {
		return err
	}
	_, err = b.pool.Exec(ctx,
		`INSERT INTO config (key, value) VALUES ($1, $2)
		 ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value`,
		authKey(a), data)
	return err
}

// authKey derives the config table key from the concrete Auther type.
func authKey(a auth.Auther) string {
	switch a.(type) {
	case *auth.JSONAuth:
		return "auth_password"
	case *auth.ProxyAuth:
		return "auth_proxy"
	case *auth.NoAuth:
		return "auth_noauth"
	default:
		return "auth_unknown"
	}
}
