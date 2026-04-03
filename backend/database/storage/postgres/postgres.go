package postgres

import (
	"context"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/gtsteffaniak/filebrowser/backend/auth"
	"github.com/gtsteffaniak/filebrowser/backend/common/settings"
	"github.com/gtsteffaniak/filebrowser/backend/database/access"
	"github.com/gtsteffaniak/filebrowser/backend/database/dbindex"
	"github.com/gtsteffaniak/filebrowser/backend/database/share"
	"github.com/gtsteffaniak/filebrowser/backend/database/users"
)

// PostgresStore is the PostgreSQL-backed implementation of database.Store.
type PostgresStore struct {
	Users    *users.Storage
	Share    *share.Storage
	Auth     *auth.Storage
	Settings *settings.Storage
	Access   *access.Storage
	Indexing *dbindex.Storage
	pool     *pgxpool.Pool
}

// NewStorage opens a PostgreSQL connection pool, runs migrations,
// and wires up all sub-storages.
func NewStorage(ctx context.Context, connString string) (*PostgresStore, error) {
	pool, err := pgxpool.New(ctx, connString)
	if err != nil {
		return nil, err
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		return nil, err
	}

	if err := RunMigrations(connString); err != nil {
		pool.Close()
		return nil, err
	}

	usersBack := &usersBackend{pool: pool}
	userStore := users.NewStorage(usersBack)

	authBack := &authBackend{pool: pool}
	authStore, err := auth.NewStorage(authBack, userStore)
	if err != nil {
		pool.Close()
		return nil, err
	}

	accessBack := &pgAccessDB{pool: pool}
	accessStore := access.NewStorage(accessBack, userStore)

	return &PostgresStore{
		Users:    userStore,
		Share:    share.NewStorage(&shareBackend{pool: pool}, userStore),
		Auth:     authStore,
		Settings: settings.NewStorage(&settingsBackend{pool: pool}),
		Access:   accessStore,
		Indexing: dbindex.NewStorage(&indexingBackend{pool: pool}),
		pool:     pool,
	}, nil
}

// Close releases the connection pool.
func (s *PostgresStore) Close() {
	if s.pool != nil {
		s.pool.Close()
	}
}

// Store interface implementation
func (s *PostgresStore) GetUsers() *users.Storage    { return s.Users }
func (s *PostgresStore) GetShare() *share.Storage    { return s.Share }
func (s *PostgresStore) GetAuth() *auth.Storage      { return s.Auth }
func (s *PostgresStore) GetSettings() *settings.Storage { return s.Settings }
func (s *PostgresStore) GetAccess() *access.Storage  { return s.Access }
func (s *PostgresStore) GetIndexing() *dbindex.Storage { return s.Indexing }
