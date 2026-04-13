package postgres

import (
	"context"
	"encoding/json"
	"fmt"
	"reflect"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/gtsteffaniak/filebrowser/backend/common/errors"
	"github.com/gtsteffaniak/filebrowser/backend/common/utils"
	"github.com/gtsteffaniak/filebrowser/backend/database/users"
)

type usersBackend struct {
	pool *pgxpool.Pool
}

func (b *usersBackend) GetBy(i interface{}) (*users.User, error) {
	ctx := context.Background()
	var row pgx.Row
	switch v := i.(type) {
	case uint:
		row = b.pool.QueryRow(ctx,
			`SELECT id, username, password, login_method, lock_password,
			        otp_enabled, totp_secret, totp_nonce, show_first_login,
			        version, permissions, scopes, tokens, settings
			 FROM users WHERE id = $1`, v)
	case int:
		row = b.pool.QueryRow(ctx,
			`SELECT id, username, password, login_method, lock_password,
			        otp_enabled, totp_secret, totp_nonce, show_first_login,
			        version, permissions, scopes, tokens, settings
			 FROM users WHERE id = $1`, uint(v))
	case string:
		row = b.pool.QueryRow(ctx,
			`SELECT id, username, password, login_method, lock_password,
			        otp_enabled, totp_secret, totp_nonce, show_first_login,
			        version, permissions, scopes, tokens, settings
			 FROM users WHERE username = $1`, v)
	default:
		return nil, errors.ErrInvalidDataType
	}
	return scanUser(row)
}

func (b *usersBackend) Gets() ([]*users.User, error) {
	ctx := context.Background()
	rows, err := b.pool.Query(ctx,
		`SELECT id, username, password, login_method, lock_password,
		        otp_enabled, totp_secret, totp_nonce, show_first_login,
		        version, permissions, scopes, tokens, settings
		 FROM users ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var result []*users.User
	for rows.Next() {
		u, err := scanUser(rows)
		if err != nil {
			return nil, err
		}
		result = append(result, u)
	}
	return result, rows.Err()
}

func (b *usersBackend) Save(u *users.User, changePass bool, disableScopeChange bool) error {
	ctx := context.Background()
	// Hash password when changing it — mirrors bolt backend behaviour.
	if u.LoginMethod == users.LoginMethodPassword && changePass && u.Password != "" {
		hashed, err := utils.HashPwd(u.Password)
		if err != nil {
			return fmt.Errorf("hashing password: %w", err)
		}
		u.Password = hashed
	}
	permJSON, err := json.Marshal(u.Permissions)
	if err != nil {
		return err
	}
	scopesJSON, err := json.Marshal(u.Scopes)
	if err != nil {
		return err
	}
	tokensJSON, err := json.Marshal(u.Tokens)
	if err != nil {
		return err
	}
	settingsJSON, err := marshalUserSettings(u)
	if err != nil {
		return err
	}

	if u.ID == 0 {
		// INSERT new user — let SERIAL assign the ID
		err = b.pool.QueryRow(ctx,
			`INSERT INTO users (username, password, login_method, lock_password,
			        otp_enabled, totp_secret, totp_nonce, show_first_login,
			        version, permissions, scopes, tokens, settings)
			 VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
			 ON CONFLICT (username) DO UPDATE SET
			        password         = EXCLUDED.password,
			        login_method     = EXCLUDED.login_method,
			        lock_password    = EXCLUDED.lock_password,
			        otp_enabled      = EXCLUDED.otp_enabled,
			        totp_secret      = EXCLUDED.totp_secret,
			        totp_nonce       = EXCLUDED.totp_nonce,
			        show_first_login = EXCLUDED.show_first_login,
			        version          = EXCLUDED.version,
			        permissions      = EXCLUDED.permissions,
			        scopes           = EXCLUDED.scopes,
			        tokens           = EXCLUDED.tokens,
			        settings         = EXCLUDED.settings
			 RETURNING id`,
			u.Username, u.Password, string(u.LoginMethod), u.LockPassword,
			u.OtpEnabled, u.TOTPSecret, u.TOTPNonce, u.ShowFirstLogin,
			u.Version, permJSON, scopesJSON, tokensJSON, settingsJSON,
		).Scan(&u.ID)
	} else {
		// UPDATE existing user by ID
		_, err = b.pool.Exec(ctx,
			`UPDATE users SET
			        username         = $2,
			        password         = $3,
			        login_method     = $4,
			        lock_password    = $5,
			        otp_enabled      = $6,
			        totp_secret      = $7,
			        totp_nonce       = $8,
			        show_first_login = $9,
			        version          = $10,
			        permissions      = $11,
			        scopes           = $12,
			        tokens           = $13,
			        settings         = $14
			 WHERE id = $1`,
			u.ID, u.Username, u.Password, string(u.LoginMethod), u.LockPassword,
			u.OtpEnabled, u.TOTPSecret, u.TOTPNonce, u.ShowFirstLogin,
			u.Version, permJSON, scopesJSON, tokensJSON, settingsJSON,
		)
	}
	return err
}

func (b *usersBackend) Update(u *users.User, actorIsAdmin bool, fields ...string) error {
	// Load the current user first
	existing, err := b.GetBy(u.ID)
	if err != nil {
		return err
	}

	// Apply the updated fields onto the existing user via reflection
	uVal := reflect.ValueOf(u).Elem()
	eVal := reflect.ValueOf(existing).Elem()
	eType := eVal.Type()

	for _, fieldName := range fields {
		// handle embedded NonAdminEditable fields
		found := false
		for i := 0; i < eType.NumField(); i++ {
			f := eType.Field(i)
			if f.Anonymous {
				embedded := eVal.Field(i)
				embType := embedded.Type()
				for j := 0; j < embType.NumField(); j++ {
					if embType.Field(j).Name == fieldName {
						srcField := uVal.FieldByName(fieldName)
						if srcField.IsValid() {
							embedded.Field(j).Set(srcField)
						}
						found = true
						break
					}
				}
			}
			if found {
				break
			}
			if f.Name == fieldName {
				srcField := uVal.FieldByName(fieldName)
				if srcField.IsValid() {
					eVal.Field(i).Set(srcField)
				}
				found = true
				break
			}
		}
	}

	// Persist the merged user
	return b.Save(existing, false, true)
}

func (b *usersBackend) DeleteByID(id uint) error {
	ctx := context.Background()
	_, err := b.pool.Exec(ctx, `DELETE FROM users WHERE id = $1`, id)
	return err
}

func (b *usersBackend) DeleteByUsername(username string) error {
	ctx := context.Background()
	_, err := b.pool.Exec(ctx, `DELETE FROM users WHERE username = $1`, username)
	return err
}

// scanUser scans one row into a User struct.
func scanUser(row interface {
	Scan(dest ...any) error
}) (*users.User, error) {
	u := &users.User{}
	var loginMethod string
	var permJSON, scopesJSON, tokensJSON, settingsJSON []byte
	err := row.Scan(
		&u.ID, &u.Username, &u.Password, &loginMethod, &u.LockPassword,
		&u.OtpEnabled, &u.TOTPSecret, &u.TOTPNonce, &u.ShowFirstLogin,
		&u.Version, &permJSON, &scopesJSON, &tokensJSON, &settingsJSON,
	)
	if err != nil {
		if err == pgx.ErrNoRows {
			return nil, errors.ErrNotExist
		}
		return nil, err
	}
	u.LoginMethod = users.LoginMethod(loginMethod)
	if err := json.Unmarshal(permJSON, &u.Permissions); err != nil {
		return nil, fmt.Errorf("unmarshal permissions: %w", err)
	}
	if err := json.Unmarshal(scopesJSON, &u.Scopes); err != nil {
		return nil, fmt.Errorf("unmarshal scopes: %w", err)
	}
	if err := json.Unmarshal(tokensJSON, &u.Tokens); err != nil {
		return nil, fmt.Errorf("unmarshal tokens: %w", err)
	}
	if err := unmarshalUserSettings(settingsJSON, u); err != nil {
		return nil, fmt.Errorf("unmarshal settings: %w", err)
	}
	return u, nil
}

// marshalUserSettings serializes NonAdminEditable fields into JSONB.
// Password is excluded — it is stored in the dedicated `password` column as a bcrypt hash.
func marshalUserSettings(u *users.User) ([]byte, error) {
	m := map[string]interface{}{}
	v := reflect.ValueOf(u.NonAdminEditable)
	t := v.Type()
	for i := 0; i < t.NumField(); i++ {
		field := t.Field(i)
		tag := field.Tag.Get("json")
		key := strings.Split(tag, ",")[0]
		if key == "" || key == "-" {
			key = field.Name
		}
		// Password lives in the `password` column — never store in settings JSONB
		if key == "password" {
			continue
		}
		m[key] = v.Field(i).Interface()
	}
	return json.Marshal(m)
}

// unmarshalUserSettings deserializes JSONB settings back into NonAdminEditable fields,
// then restores the bcrypt hash from the dedicated password column.
func unmarshalUserSettings(data []byte, u *users.User) error {
	if len(data) == 0 {
		return nil
	}
	// Save the bcrypt hash before unmarshaling — the settings JSONB must not overwrite it
	savedPassword := u.Password
	if err := json.Unmarshal(data, &u.NonAdminEditable); err != nil {
		return err
	}
	// Restore the hashed password from the password column
	u.Password = savedPassword
	return nil
}
