package db

// Une base chiffrée par une version PRÉCÉDENTE du moteur SQLite doit toujours s'ouvrir.
//
// Le chiffrement de la base repose sur github.com/ncruces/go-sqlite3 (VFS chiffrant, moteur SQLite compilé en
// WebAssembly). Une mise à jour de ce module — Dependabot en propose chaque semaine — peut changer le format
// ou le moteur : une installation réelle, dont la base a été chiffrée des mois plus tôt, ne s'ouvrirait plus,
// et la comptabilité de dix ans resterait inaccessible. Les autres tests ne le verraient pas : ils chiffrent
// et relisent avec la MÊME version.
//
// testdata/base_chiffree_go-sqlite3_v0.35.3.db a été écrite par go-sqlite3 v0.35.3 (LedgerAlps 1.6.6), avec
// la clé ci-dessous (une clé de test, sans valeur). Ce test l'ouvre avec la version du module en vigueur.
// S'il échoue après une mise à jour : NE PAS fusionner ; une migration du format est à écrire d'abord.
//
// Vérifié lors de la montée 0.35.3 → 0.38.2 (PR Dependabot #12) : base écrite par l'ancienne version, relue,
// contrôlée et modifiée par la nouvelle, et l'inverse.

import (
	"encoding/hex"
	"os"
	"path/filepath"
	"testing"
)

const (
	baseChiffreeV0353    = "testdata/base_chiffree_go-sqlite3_v0.35.3.db"
	cleBaseChiffreeV0353 = "4869931d3b1b5f2ea58532b433b8f66c3a0225ee04bba6bb7c7ceab4e23b9b50"
)

func TestUneBaseChiffreeParLaVersionPrecedenteSOuvreEncore(t *testing.T) {
	// Une copie : le test écrit dans la base, testdata doit rester intact.
	octets, err := os.ReadFile(baseChiffreeV0353)
	if err != nil {
		t.Fatalf("base de référence absente: %v", err)
	}
	path := filepath.Join(t.TempDir(), "ledgeralps.db")
	if err := os.WriteFile(path, octets, 0o600); err != nil {
		t.Fatal(err)
	}
	cle, err := hex.DecodeString(cleBaseChiffreeV0353)
	if err != nil {
		t.Fatal(err)
	}

	if enc, err := IsDatabaseEncrypted(path); err != nil || !enc {
		t.Fatalf("la base de référence n'est plus reconnue comme chiffrée (%v, %v)", enc, err)
	}
	d, err := OpenEncryptedWithKey(path, cle)
	if err != nil {
		t.Fatalf("une base chiffrée par go-sqlite3 v0.35.3 ne s'ouvre plus: %v", err)
	}
	var n int
	if err := d.QueryRow(`SELECT count(*) FROM invoices`).Scan(&n); err != nil || n != 200 {
		t.Fatalf("lecture: %d lignes (%v), attendu 200", n, err)
	}
	var integrite string
	if err := d.QueryRow(`PRAGMA integrity_check`).Scan(&integrite); err != nil || integrite != "ok" {
		t.Fatalf("integrity_check = %q (%v)", integrite, err)
	}
	// Écrire avec la version en vigueur, puis relire après réouverture.
	if _, err := d.Exec(`UPDATE invoices SET client = 'écrit par la version en vigueur' WHERE id = 'F-2026-0000'`); err != nil {
		t.Fatalf("écriture: %v", err)
	}
	d.Close()
	d, err = OpenEncryptedWithKey(path, cle)
	if err != nil {
		t.Fatalf("réouverture: %v", err)
	}
	defer d.Close()
	var client string
	if err := d.QueryRow(`SELECT client FROM invoices WHERE id = 'F-2026-0000'`).Scan(&client); err != nil || client != "écrit par la version en vigueur" {
		t.Fatalf("écriture non relue après réouverture: %q (%v)", client, err)
	}
}

// La mauvaise clé reste refusée sur la base de référence : sans ce contrôle, le test précédent passerait
// aussi pour un fichier qui ne serait plus chiffré du tout.
func TestLaBaseDeReferenceRefuseUneAutreCle(t *testing.T) {
	octets, err := os.ReadFile(baseChiffreeV0353)
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "ledgeralps.db")
	if err := os.WriteFile(path, octets, 0o600); err != nil {
		t.Fatal(err)
	}
	autre := make([]byte, 32)
	if d, err := OpenEncryptedWithKey(path, autre); err == nil {
		var n int
		qerr := d.QueryRow(`SELECT count(*) FROM invoices`).Scan(&n)
		d.Close()
		if qerr == nil {
			t.Fatal("la base de référence s'ouvre et se lit avec une autre clé")
		}
	}
}
