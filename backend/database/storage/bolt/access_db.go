package bolt

import (
	storm "github.com/asdine/storm/v3"
	"github.com/gtsteffaniak/filebrowser/backend/common/errors"
)

// boltAccessDB implements access.DBBackend using BoltDB (storm).
type boltAccessDB struct {
	db *storm.DB
}

// NewAccessDB returns an access.DBBackend backed by BoltDB.
func NewAccessDB(db *storm.DB) *boltAccessDB {
	return &boltAccessDB{db: db}
}

func (b *boltAccessDB) SaveAccessRules(data []byte) error {
	return SaveAccessRules(b.db, "rules", data)
}

func (b *boltAccessDB) LoadAccessRules() ([]byte, error) {
	var data []byte
	err := GetAccessRules(b.db, "rules", &data)
	if err == errors.ErrNotExist {
		return nil, nil
	}
	return data, err
}
