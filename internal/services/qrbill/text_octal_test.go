package qrbill

import "testing"

// Un échappement octal d'une chaîne PDF va jusqu'à \777 (511) : ISO 32000-1 §7.3.4.2 veut qu'on ignore le
// débordement de poids fort, donc qu'on garde l'octet de poids faible. \501 vaut 321, soit 65 (« A »).
func TestUnEchappementOctalGardeLOctetDePoidsFaible(t *testing.T) {
	for raw, want := range map[string]string{
		`\101`:     "A",
		`\101\102`: "AB",
		`\501`:     "A", // 0o501 = 321 → 321 & 0xFF = 65
		`\377`:     "ÿ", // 0xFF en WinAnsi
		`\777`:     "ÿ", // 0o777 = 511 → 511 & 0xFF = 255
		`\12x`:     "\nx",
	} {
		if got := decodePDFText(raw); got != want {
			t.Errorf("decodePDFText(%q) = %q, attendu %q", raw, got, want)
		}
	}
}
