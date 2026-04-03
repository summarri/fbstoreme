package postgres

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/gtsteffaniak/filebrowser/backend/common/errors"
	"github.com/gtsteffaniak/filebrowser/backend/database/dbindex"
)

type indexingBackend struct {
	pool *pgxpool.Pool
}

const indexSelectCols = `source, path, complexity, num_dirs, num_files, scanners`

func (b *indexingBackend) All() ([]*dbindex.IndexInfo, error) {
	ctx := context.Background()
	rows, err := b.pool.Query(ctx, `SELECT `+indexSelectCols+` FROM index_metadata`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanIndexRows(rows)
}

func (b *indexingBackend) GetByPath(path string) (*dbindex.IndexInfo, error) {
	ctx := context.Background()
	row := b.pool.QueryRow(ctx,
		`SELECT `+indexSelectCols+` FROM index_metadata WHERE path = $1 LIMIT 1`, path)
	return scanIndexRow(row)
}

func (b *indexingBackend) GetBySource(source string) ([]*dbindex.IndexInfo, error) {
	ctx := context.Background()
	rows, err := b.pool.Query(ctx,
		`SELECT `+indexSelectCols+` FROM index_metadata WHERE source = $1`, source)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanIndexRows(rows)
}

func (b *indexingBackend) Save(info *dbindex.IndexInfo) error {
	ctx := context.Background()
	scannersJSON, err := json.Marshal(info.Scanners)
	if err != nil {
		return fmt.Errorf("marshal scanners: %w", err)
	}
	_, err = b.pool.Exec(ctx, `
		INSERT INTO index_metadata (source, path, complexity, num_dirs, num_files, scanners)
		VALUES ($1,$2,$3,$4,$5,$6)
		ON CONFLICT (source, path) DO UPDATE SET
		        complexity = EXCLUDED.complexity,
		        num_dirs   = EXCLUDED.num_dirs,
		        num_files  = EXCLUDED.num_files,
		        scanners   = EXCLUDED.scanners`,
		info.Source, info.Path, info.Complexity, info.NumDirs, info.NumFiles, scannersJSON,
	)
	return err
}

func (b *indexingBackend) Delete(path string) error {
	ctx := context.Background()
	_, err := b.pool.Exec(ctx, `DELETE FROM index_metadata WHERE path = $1`, path)
	return err
}

func scanIndexRow(row pgx.Row) (*dbindex.IndexInfo, error) {
	info := &dbindex.IndexInfo{}
	var scannersJSON []byte
	err := row.Scan(&info.Source, &info.Path, &info.Complexity, &info.NumDirs, &info.NumFiles, &scannersJSON)
	if err != nil {
		if err == pgx.ErrNoRows {
			return nil, errors.ErrNotExist
		}
		return nil, err
	}
	if err := json.Unmarshal(scannersJSON, &info.Scanners); err != nil {
		return nil, fmt.Errorf("unmarshal scanners: %w", err)
	}
	return info, nil
}

func scanIndexRows(rows pgx.Rows) ([]*dbindex.IndexInfo, error) {
	var result []*dbindex.IndexInfo
	for rows.Next() {
		info := &dbindex.IndexInfo{}
		var scannersJSON []byte
		if err := rows.Scan(&info.Source, &info.Path, &info.Complexity, &info.NumDirs, &info.NumFiles, &scannersJSON); err != nil {
			return nil, err
		}
		if err := json.Unmarshal(scannersJSON, &info.Scanners); err != nil {
			return nil, fmt.Errorf("unmarshal scanners: %w", err)
		}
		result = append(result, info)
	}
	return result, rows.Err()
}
