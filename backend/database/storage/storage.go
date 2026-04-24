package storage

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	storm "github.com/asdine/storm/v3"
	"github.com/gtsteffaniak/filebrowser/backend/adapters/fs/fileutils"
	"github.com/gtsteffaniak/filebrowser/backend/common/settings"
	"github.com/gtsteffaniak/filebrowser/backend/common/utils"
	"github.com/gtsteffaniak/filebrowser/backend/database"
	"github.com/gtsteffaniak/filebrowser/backend/database/storage/bolt"
	"github.com/gtsteffaniak/filebrowser/backend/database/storage/postgres"
	"github.com/gtsteffaniak/filebrowser/backend/database/users"
	"github.com/gtsteffaniak/go-logger/logger"
)

var userStore *users.Storage

func InitializeDb(path string) (database.Store, bool, error) {
	if settings.Config.Server.DatabaseType == "postgres" {
		return initPostgres()
	}
	return initBolt(path)
}

func initPostgres() (database.Store, bool, error) {
	connString := settings.Config.Server.PostgresUrl
	store, err := postgres.NewStorage(context.Background(), connString)
	if err != nil {
		return nil, false, fmt.Errorf("postgres init: %w", err)
	}
	_ = store.GetAccess().LoadFromDB()
	store.GetShare().LoadShareCacheFromDB()
	userStore = store.GetUsers()

	// Check if this is a first-run (no users in DB) and run setup if so
	existingUsers, err := userStore.Gets()
	hasUsers := err == nil && len(existingUsers) > 0
	if !hasUsers {
		settings.Env.IsFirstLoad = true
		quickSetup(store)
	}
	migrateUserDirs(store)
	return store, hasUsers, nil
}

func initBolt(path string) (database.Store, bool, error) {
	logger.Debugf("Initializing database: %v", path)
	exists, err := dbExists(path)
	if err != nil {
		panic(err)
	}
	db, err := storm.Open(path)
	if err != nil {
		if strings.Contains(err.Error(), "timeout") {
			logger.Fatal("the database is locked, please close all other instances of filebrowser before starting.")
		}
		logger.Fatalf("could not open database: %v", err)
	}
	store, err := bolt.NewStorage(db)
	if err != nil {
		return nil, exists, err
	}
	// Load access rules from DB on startup
	_ = store.Access.LoadFromDB()
	// Load share cache from DB so shareByHash/shareByPath are populated at startup
	store.Share.LoadShareCacheFromDB()
	userStore = store.Users
	err = bolt.Save(db, "version", 2)
	if err != nil {
		return nil, exists, err
	}
	if !exists {
		if settings.Env.IsPlaywright || settings.Env.IsDevMode {
			settings.Env.IsFirstLoad = false
		} else {
			settings.Env.IsFirstLoad = true
		}
		quickSetup(store)
	}
	migrateUserDirs(store)
	return store, exists, err
}

func dbExists(path string) (bool, error) {
	stat, err := os.Stat(path)
	if err == nil {
		return stat.Size() != 0, nil
	}

	if os.IsNotExist(err) {
		d := filepath.Dir(path)
		_, err = os.Stat(d)
		if os.IsNotExist(err) {
			if err = os.MkdirAll(d, fileutils.PermDir); err != nil {
				return false, err
			}
			return false, nil
		}
	}

	return false, err
}

// migrateUserDirs ensures every user has a per-user subdirectory when
// createUserDir is enabled. It runs at startup and is idempotent.
func migrateUserDirs(store database.Store) {
	needsMigration := false
	for _, source := range settings.Config.Server.Sources {
		if source.Config.CreateUserDir {
			needsMigration = true
			break
		}
	}
	if !needsMigration {
		return
	}

	allUsers, err := store.GetUsers().Gets()
	if err != nil {
		logger.Errorf("migrateUserDirs: failed to list users: %v", err)
		return
	}

	for _, u := range allUsers {
		updated := false
		for i, scope := range u.Scopes {
			source, ok := settings.Config.Server.SourceMap[scope.Name]
			if !ok || !source.Config.CreateUserDir {
				continue
			}
			cleanedName := users.CleanUsername(u.Username)
			// Already migrated — scope already ends with the username
			if filepath.Base(scope.Scope) == cleanedName {
				continue
			}
			// Only migrate users that are still at the default root scope
			if scope.Scope != source.Config.DefaultUserScope {
				continue
			}
			newScope := utils.JoinPathAsUnix(scope.Scope, cleanedName)
			fullPath := filepath.Join(source.Path, filepath.FromSlash(newScope))
			if err := os.MkdirAll(fullPath, fileutils.PermDir); err != nil {
				logger.Errorf("migrateUserDirs: mkdir %s for user %s: %v", fullPath, u.Username, err)
				continue
			}
			u.Scopes[i].Scope = newScope
			updated = true
			logger.Infof("migrateUserDirs: user %q migrated to scope %s", u.Username, newScope)
		}
		if updated {
			if err := store.GetUsers().Update(u, true, "Scopes"); err != nil {
				logger.Errorf("migrateUserDirs: update scopes for user %s: %v", u.Username, err)
			}
		}
	}
}

func quickSetup(store database.Store) {
	settings.Config.Auth.Key = utils.GenerateKey()
	err := store.GetSettings().Save(&settings.Config)
	utils.CheckErr("store.Settings.Save", err)
	err = store.GetSettings().SaveServer(&settings.Config.Server)
	utils.CheckErr("store.Settings.SaveServer", err)
	passwordAuth := settings.Config.Auth.Methods.PasswordAuth.Enabled
	noAuth := settings.Config.Auth.Methods.NoAuth
	if passwordAuth || noAuth {
		user := &users.User{}
		settings.ApplyUserDefaults(user)
		user.Username = settings.Config.Auth.AdminUsername
		if settings.Config.Auth.AdminPassword == "" {
			settings.Config.Auth.AdminPassword = "admin"
		}
		user.Password = settings.Config.Auth.AdminPassword
		user.Permissions.Admin = true
		user.Scopes = []users.SourceScope{}
		for _, val := range settings.Config.Server.Sources {
			user.Scopes = append(user.Scopes, users.SourceScope{
				Name:  val.Path, // backend name is path
				Scope: "",
			})
		}
		user.LockPassword = false
		user.Permissions = settings.AdminPerms()
		user.ShowFirstLogin = settings.Env.IsFirstLoad && user.Permissions.Admin
		logger.Debugf("Creating user as admin: %v %v", user.Username, user.Password)
		err = store.GetUsers().Save(user, true, true)
		utils.CheckErr("store.Users.Save", err)
	}
}

// create new user
func CreateUser(userInfo users.User, permissions users.Permissions) error {
	newUser := &userInfo
	newUser.ShowFirstLogin = settings.Env.IsFirstLoad && newUser.Permissions.Admin
	if userInfo.LoginMethod == "password" {
		if userInfo.Password == "" {
			return fmt.Errorf("password is required to create a password login user")
		}
	} else {
		hashpass, err := utils.HashPwd(userInfo.Username)
		if err != nil {
			return err
		}
		userInfo.Password = hashpass
	}
	// must have username
	if userInfo.Username == "" {
		return fmt.Errorf("username is required to create a user")
	}
	settings.ApplyUserDefaults(newUser)
	newUser.Permissions = permissions
	logger.Debugf("Creating user: %v %v", userInfo.Username, userInfo.Scopes)
	// create new home directories
	err := userStore.Save(newUser, true, false)
	if err != nil {
		return err
	}
	return nil
}
