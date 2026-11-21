package enrich

import (
	"os"
	"testing"

	"github.com/JoshSr-AI/aegis-secops-console/db"
)

func TestMain(m *testing.M) {
	db.SuffixTestDatabase("enrich")
	os.Exit(m.Run())
}
