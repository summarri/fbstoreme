package access

// DBBackend abstracts persistence for the access rules storage.
// This decouples access.Storage from storm/BoltDB so that
// PostgreSQL (or any other backend) can be used instead.
type DBBackend interface {
	SaveAccessRules(data []byte) error
	LoadAccessRules() ([]byte, error)
}
