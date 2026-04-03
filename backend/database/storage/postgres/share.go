package postgres

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/gtsteffaniak/filebrowser/backend/common/errors"
	"github.com/gtsteffaniak/filebrowser/backend/database/share"
)

type shareBackend struct {
	pool *pgxpool.Pool
}

const shareSelectCols = `hash, user_id, source, path, expire, password_hash,
	token, downloads, version, user_downloads, common`

func (b *shareBackend) All() ([]*share.Link, error) {
	ctx := context.Background()
	rows, err := b.pool.Query(ctx, `SELECT `+shareSelectCols+` FROM shares`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanLinks(rows)
}

func (b *shareBackend) FindByUserID(id uint) ([]*share.Link, error) {
	ctx := context.Background()
	rows, err := b.pool.Query(ctx,
		`SELECT `+shareSelectCols+` FROM shares WHERE user_id = $1`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanLinks(rows)
}

func (b *shareBackend) GetByHash(hash string) (*share.Link, error) {
	ctx := context.Background()
	row := b.pool.QueryRow(ctx,
		`SELECT `+shareSelectCols+` FROM shares WHERE hash = $1`, hash)
	l, err := scanLink(row)
	if err != nil {
		return nil, err
	}
	return l, nil
}

func (b *shareBackend) GetCommonShareByHash(hash string) (*share.CommonShare, error) {
	l, err := b.GetByHash(hash)
	if err != nil {
		return nil, err
	}
	l.Source = ""
	l.Path = ""
	l.AllowedUsernames = nil
	l.DownloadsLimit = 0
	l.CommonShare.HasPassword = l.HasPassword()
	return &l.CommonShare, nil
}

func (b *shareBackend) GetPermanent(path, source string, id uint) (*share.Link, error) {
	ctx := context.Background()
	row := b.pool.QueryRow(ctx,
		`SELECT `+shareSelectCols+` FROM shares
		 WHERE path = $1 AND source = $2 AND expire = 0 AND user_id = $3
		 LIMIT 1`, path, source, id)
	l, err := scanLink(row)
	if err == errors.ErrNotExist {
		// return empty link (matches BoltDB behaviour)
		return &share.Link{}, nil
	}
	return l, err
}

func (b *shareBackend) GetBySourcePath(path, source string) ([]*share.Link, error) {
	ctx := context.Background()
	rows, err := b.pool.Query(ctx,
		`SELECT `+shareSelectCols+` FROM shares WHERE path = $1 AND source = $2`,
		path, source)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanLinks(rows)
}

func (b *shareBackend) Gets(path, source string, id uint) ([]*share.Link, error) {
	ctx := context.Background()
	rows, err := b.pool.Query(ctx,
		`SELECT `+shareSelectCols+` FROM shares
		 WHERE path = $1 AND source = $2 AND user_id = $3`,
		path, source, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanLinks(rows)
}

func (b *shareBackend) Save(l *share.Link) error {
	ctx := context.Background()
	commonJSON, err := json.Marshal(l.CommonShare)
	if err != nil {
		return fmt.Errorf("marshal CommonShare: %w", err)
	}
	downloadsJSON, err := json.Marshal(l.UserDownloads)
	if err != nil {
		return fmt.Errorf("marshal UserDownloads: %w", err)
	}
	_, err = b.pool.Exec(ctx, `
		INSERT INTO shares (hash, user_id, source, path, expire, password_hash,
		                    token, downloads, version, user_downloads, common)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
		ON CONFLICT (hash) DO UPDATE SET
		        user_id       = EXCLUDED.user_id,
		        source        = EXCLUDED.source,
		        path          = EXCLUDED.path,
		        expire        = EXCLUDED.expire,
		        password_hash = EXCLUDED.password_hash,
		        token         = EXCLUDED.token,
		        downloads     = EXCLUDED.downloads,
		        version       = EXCLUDED.version,
		        user_downloads = EXCLUDED.user_downloads,
		        common        = EXCLUDED.common`,
		l.Hash, l.UserID, l.Source, l.Path, l.Expire, l.PasswordHash,
		l.Token, l.Downloads, l.Version, downloadsJSON, commonJSON,
	)
	return err
}

func (b *shareBackend) Delete(hash string) error {
	ctx := context.Background()
	_, err := b.pool.Exec(ctx, `DELETE FROM shares WHERE hash = $1`, hash)
	return err
}

func scanLink(row pgx.Row) (*share.Link, error) {
	l := &share.Link{}
	var commonJSON, downloadsJSON []byte
	err := row.Scan(
		&l.Hash, &l.UserID, &l.Source, &l.Path, &l.Expire, &l.PasswordHash,
		&l.Token, &l.Downloads, &l.Version, &downloadsJSON, &commonJSON,
	)
	if err != nil {
		if err == pgx.ErrNoRows {
			return nil, errors.ErrNotExist
		}
		return nil, err
	}
	if err := json.Unmarshal(commonJSON, &l.CommonShare); err != nil {
		return nil, fmt.Errorf("unmarshal CommonShare: %w", err)
	}
	if err := json.Unmarshal(downloadsJSON, &l.UserDownloads); err != nil {
		return nil, fmt.Errorf("unmarshal UserDownloads: %w", err)
	}
	return l, nil
}

func scanLinks(rows pgx.Rows) ([]*share.Link, error) {
	var result []*share.Link
	for rows.Next() {
		l := &share.Link{}
		var commonJSON, downloadsJSON []byte
		err := rows.Scan(
			&l.Hash, &l.UserID, &l.Source, &l.Path, &l.Expire, &l.PasswordHash,
			&l.Token, &l.Downloads, &l.Version, &downloadsJSON, &commonJSON,
		)
		if err != nil {
			return nil, err
		}
		if err := json.Unmarshal(commonJSON, &l.CommonShare); err != nil {
			return nil, fmt.Errorf("unmarshal CommonShare: %w", err)
		}
		if err := json.Unmarshal(downloadsJSON, &l.UserDownloads); err != nil {
			return nil, fmt.Errorf("unmarshal UserDownloads: %w", err)
		}
		result = append(result, l)
	}
	return result, rows.Err()
}
