package files

import (
	"fmt"
	"io/fs"
	"os"
	"path/filepath"

	"github.com/gtsteffaniak/filebrowser/backend/common/settings"
	"github.com/gtsteffaniak/filebrowser/backend/common/utils"
	"github.com/gtsteffaniak/filebrowser/backend/database/users"
	"github.com/gtsteffaniak/go-logger/logger"
)

// MakeUserDir makes the user directory according to settings.
func MakeUserDir(fullPath string) error {
	if err := os.MkdirAll(fullPath, os.ModePerm); err != nil {
		return err
	}
	return nil
}

func MakeUserDirs(u *users.User, disableScopeChange bool) error {
	cleanedUserName := users.CleanUsername(u.Username)
	if cleanedUserName == "" || cleanedUserName == "-" || cleanedUserName == "." {
		return fmt.Errorf("MakeUserDirs: invalid user for home dir creation: [%s]", u.Username)
	}
	for i, scope := range u.Scopes {
		source, ok := settings.Config.Server.SourceMap[scope.Name]
		if !ok {
			logger.Errorf("MakeUserDirs: source not found: %s", scope.Name)
			continue
		}
		// create directory and append user name
		if filepath.Base(scope.Scope) != cleanedUserName && source.Config.CreateUserDir && !disableScopeChange {
			fullPath := filepath.Join(source.Path, scope.Scope, cleanedUserName)
			parentDir := filepath.Join(source.Path, scope.Scope)
			// If parent directory doesn't exist and createUserDir is enabled, create it
			if !Exists(parentDir) {
				if err := MakeUserDir(parentDir); err != nil {
					logger.Errorf("MakeUserDirs: failed to create parent scope directory: %s - %v", scope.Scope, err)
					continue
				}
			}
			// Use JoinPathAsUnix to ensure scope remains in Unix format (forward slashes)
			scope.Scope = utils.JoinPathAsUnix(scope.Scope, cleanedUserName)
			err := MakeUserDir(fullPath)
			if err != nil {
				logger.Errorf("MakeUserDirs: failed to create user home dir: %s", err)
				// Continue to next scope even if this one failed
			}
		} else if filepath.Base(scope.Scope) == cleanedUserName && source.Config.CreateUserDir {
			// create directory exactly as specified
			fullPath := filepath.Join(source.Path, scope.Scope)
			parentDir := filepath.Dir(fullPath)
			if !Exists(parentDir) {
				logger.Errorf("MakeUserDirs: scope folder does not exist: %s", parentDir)
				continue
			}
			err := MakeUserDir(fullPath)
			if err != nil {
				logger.Errorf("create user: failed to create user home dir: %s", err)
				// Continue to next scope even if this one failed
			}
		} else {
			// just assigning scope to path provided, so just check that it exists
			path := filepath.Join(source.Path, scope.Scope)
			if !Exists(path) {
				logger.Errorf("MakeUserDirs: scope folder does not exist: %s", path)
				continue
			}
		}
		u.Scopes[i] = scope
	}
	return nil
}

// GetUserDiskUsage walks all of a user's scoped directories and sums file sizes in bytes.
func GetUserDiskUsage(u *users.User) int64 {
	var total int64
	for _, scope := range u.Scopes {
		source, ok := settings.Config.Server.SourceMap[scope.Name]
		if !ok {
			continue
		}
		effectiveScope := scope.Scope
		// Guard: if per-user dirs are enabled but the user still has the default root scope
		// (not yet migrated), measure their expected subdirectory instead of the whole root.
		if source.Config.CreateUserDir && effectiveScope == source.Config.DefaultUserScope {
			effectiveScope = utils.JoinPathAsUnix(effectiveScope, users.CleanUsername(u.Username))
		}
		scopedPath := filepath.Join(source.Path, filepath.FromSlash(effectiveScope))
		_ = filepath.WalkDir(scopedPath, func(_ string, d fs.DirEntry, err error) error {
			if err != nil || d.IsDir() {
				return nil
			}
			info, infoErr := d.Info()
			if infoErr != nil {
				return nil
			}
			total += info.Size()
			return nil
		})
	}
	return total
}
