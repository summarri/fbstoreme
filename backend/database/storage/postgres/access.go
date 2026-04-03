package postgres

import (
	"context"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// pgAccessDB implements access.DBBackend using PostgreSQL.
type pgAccessDB struct {
	pool *pgxpool.Pool
}

func (b *pgAccessDB) SaveAccessRules(data []byte) error {
	ctx := context.Background()
	_, err := b.pool.Exec(ctx,
		`INSERT INTO access_rules (key, value) VALUES ('rules', $1)
		 ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value`, data)
	return err
}

func (b *pgAccessDB) LoadAccessRules() ([]byte, error) {
	ctx := context.Background()
	var data []byte
	err := b.pool.QueryRow(ctx,
		`SELECT value FROM access_rules WHERE key = 'rules'`).Scan(&data)
	if err == pgx.ErrNoRows {
		return nil, nil
	}
	return data, err
}
