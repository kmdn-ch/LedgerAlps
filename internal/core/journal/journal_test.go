package journal

import (
	"errors"
	"strings"
	"testing"
)

func TestSurNeLaissePasserAucunRetourALaLigne(t *testing.T) {
	for entree, attendu := range map[any]string{
		"FA-2026-0001":                      "FA-2026-0001",
		"x\n2026/12/06 WARNING: faux":       `x\n2026/12/06 WARNING: faux`,
		"a\r\nb":                            `a\r\nb`,
		errors.New("échec\nligne inventée"): `échec\nligne inventée`,
		42:                                  "42",
	} {
		got := Sur(entree)
		if got != attendu {
			t.Errorf("Sur(%q) = %q, attendu %q", entree, got, attendu)
		}
		if strings.ContainsAny(got, "\r\n") {
			t.Errorf("Sur(%q) contient encore un retour à la ligne", entree)
		}
	}
}
