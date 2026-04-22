package activity

import (
	"sync"
	"time"

	storm "github.com/asdine/storm/v3"
	"github.com/asdine/storm/v3/q"
)

type EventType string

const (
	EventUpload   EventType = "upload"
	EventDownload EventType = "download"
	EventDelete   EventType = "delete"
	EventLogin    EventType = "login"
)

type Event struct {
	ID        int    `storm:"id,increment" json:"id"`
	UserID    uint   `storm:"index" json:"userId"`
	Username  string `storm:"index" json:"username"`
	Type      string `storm:"index" json:"type"`
	Path      string `json:"path"`
	Source    string `json:"source"`
	Timestamp int64  `storm:"index" json:"timestamp"`
	Size      int64  `json:"size"`
}

var (
	db  *storm.DB
	mu  sync.Mutex
)

// Init sets the bolt DB used for persisting activity events.
func Init(database *storm.DB) {
	mu.Lock()
	defer mu.Unlock()
	db = database
}

// Log persists an activity event. Errors are silently dropped to avoid
// disrupting the main request path.
func Log(userID uint, username string, eventType EventType, path, source string, size int64) {
	mu.Lock()
	defer mu.Unlock()
	if db == nil {
		return
	}
	event := &Event{
		UserID:    userID,
		Username:  username,
		Type:      string(eventType),
		Path:      path,
		Source:    source,
		Timestamp: time.Now().Unix(),
		Size:      size,
	}
	_ = db.Save(event)
}

// GetAll returns all events, newest first, up to limit (0 = all).
func GetAll(limit int) ([]Event, error) {
	mu.Lock()
	defer mu.Unlock()
	if db == nil {
		return nil, nil
	}
	var events []Event
	query := db.Select().OrderBy("Timestamp").Reverse()
	if limit > 0 {
		query = query.Limit(limit)
	}
	err := query.Find(&events)
	if err == storm.ErrNotFound {
		return []Event{}, nil
	}
	return events, err
}

// GetByUser returns events for a specific user, newest first, up to limit (0 = all).
func GetByUser(userID uint, limit int) ([]Event, error) {
	mu.Lock()
	defer mu.Unlock()
	if db == nil {
		return nil, nil
	}
	var events []Event
	query := db.Select(q.Eq("UserID", userID)).OrderBy("Timestamp").Reverse()
	if limit > 0 {
		query = query.Limit(limit)
	}
	err := query.Find(&events)
	if err == storm.ErrNotFound {
		return []Event{}, nil
	}
	return events, err
}

// GetRange returns events in the given Unix timestamp range [from, to], newest first.
func GetRange(from, to int64, limit int) ([]Event, error) {
	mu.Lock()
	defer mu.Unlock()
	if db == nil {
		return nil, nil
	}
	var events []Event
	query := db.Select(
		q.Gte("Timestamp", from),
		q.Lte("Timestamp", to),
	).OrderBy("Timestamp").Reverse()
	if limit > 0 {
		query = query.Limit(limit)
	}
	err := query.Find(&events)
	if err == storm.ErrNotFound {
		return []Event{}, nil
	}
	return events, err
}
