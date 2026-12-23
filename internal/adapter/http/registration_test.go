package httpserver_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type registrationMailbox struct {
	resets chan resetEmail
}

type resetEmail struct{ address, code string }

func (m *registrationMailbox) SendPasswordResetCode(_ context.Context, email, code string) error {
	m.resets <- resetEmail{email, code}
	return nil
}

func registrationBody(credentials map[string]string, email string) map[string]string {
	return map[string]string{"username": credentials["username"], "password": credentials["password"], "email": email}
}

func registerAccount(t *testing.T, f *fixture, credentials map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	email := strings.ToLower(credentials["username"]) + "@example.test"
	return request(t, f.handler, "POST", "/api/v1/auth/register", "", registrationBody(credentials, email))
}

func TestRegistrationWithoutEmailChallenge(t *testing.T) {
	f := setup(t)
	credentials := map[string]string{"username": "Researcher", "password": "correct-password"}
	status(t, request(t, f.handler, "POST", "/api/v1/auth/register", "", credentials), http.StatusBadRequest)
	status(t, request(t, f.handler, "POST", "/api/v1/auth/register", "", registrationBody(credentials, "invalid")), http.StatusBadRequest)
	status(t, request(t, f.handler, "POST", "/api/v1/auth/register/email-code", "", map[string]string{"email": "researcher@example.test"}), http.StatusNotFound)

	r := request(t, f.handler, "POST", "/api/v1/auth/register", "", registrationBody(credentials, " researcher@EXAMPLE.TEST "))
	status(t, r, http.StatusCreated)
	if strings.Contains(r.Body.String(), "researcher@example.test") || strings.Contains(r.Body.String(), "password") {
		t.Fatal("registration returned private account fields")
	}
	db, _ := f.database.Session(context.Background())
	var user struct {
		Email           string
		EmailVerifiedAt *time.Time
	}
	if err := db.Table("users").Where("username = ?", "researcher").Take(&user).Error; err != nil {
		t.Fatal(err)
	}
	if user.Email != "researcher@example.test" || user.EmailVerifiedAt != nil {
		t.Fatal("registration must retain the email without claiming verification")
	}
	status(t, request(t, f.handler, "POST", "/api/v1/auth/login", "", credentials), http.StatusOK)
	status(t, request(t, f.handler, "POST", "/api/v1/auth/register", "", registrationBody(credentials, "other@example.test")), http.StatusConflict)
	other := map[string]string{"username": "another-user", "password": "another-password"}
	status(t, request(t, f.handler, "POST", "/api/v1/auth/register", "", registrationBody(other, "researcher@example.test")), http.StatusConflict)
	select {
	case <-f.mailer.resets:
		t.Fatal("registration sent an email")
	default:
	}
}

func TestRegistrationCanRetryAfterFailedAccountWrite(t *testing.T) {
	f := setup(t)
	body := registrationBody(map[string]string{"username": "researcher", "password": "correct-password"}, "retry@example.test")
	db, _ := f.database.Session(context.Background())
	if err := db.Exec("CREATE TRIGGER reject_registration BEFORE INSERT ON users BEGIN SELECT RAISE(ABORT, 'temporary failure'); END").Error; err != nil {
		t.Fatal(err)
	}
	status(t, request(t, f.handler, "POST", "/api/v1/auth/register", "", body), http.StatusServiceUnavailable)
	if err := db.Exec("DROP TRIGGER reject_registration").Error; err != nil {
		t.Fatal(err)
	}
	status(t, request(t, f.handler, "POST", "/api/v1/auth/register", "", body), http.StatusCreated)
}

// Existing verified accounts are represented explicitly in password reset tests.
func markVerifiedEmail(t *testing.T, f *fixture, username string) {
	t.Helper()
	db, err := f.database.Session(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if err := db.Table("users").Where("username = ?", username).Update("email_verified_at", time.Now().UTC()).Error; err != nil {
		t.Fatal(err)
	}
}
