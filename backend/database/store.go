package database

import (
	"github.com/gtsteffaniak/filebrowser/backend/auth"
	"github.com/gtsteffaniak/filebrowser/backend/common/settings"
	"github.com/gtsteffaniak/filebrowser/backend/database/access"
	"github.com/gtsteffaniak/filebrowser/backend/database/dbindex"
	"github.com/gtsteffaniak/filebrowser/backend/database/share"
	"github.com/gtsteffaniak/filebrowser/backend/database/users"
)

// Store is the application-level database interface.
// Both BoltStore and PostgresStore implement this interface,
// allowing the rest of the application to be database-agnostic.
type Store interface {
	GetUsers() *users.Storage
	GetShare() *share.Storage
	GetAuth() *auth.Storage
	GetSettings() *settings.Storage
	GetAccess() *access.Storage
	GetIndexing() *dbindex.Storage
}
