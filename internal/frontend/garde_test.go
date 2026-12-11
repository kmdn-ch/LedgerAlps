package frontend

// Un garde de navigation sans boîte gèle l'interface.
//
// # Ce que faisait le défaut (audit croisé Gemini, CRIT-18)
//
// `useUnsavedGuard(dirty)` BLOQUE les changements de page tant qu'une saisie est en
// cours, puis rend l'état du blocage pour que la page affiche sa confirmation. Les
// écrans Journal et Achats appelaient le hook sans lire son retour : dès qu'un
// caractère était tapé, chaque lien du menu devenait sans effet — l'adresse ne
// changeait pas, aucune boîte n'apparaissait — jusqu'au rechargement de la page,
// c'est-à-dire jusqu'à la perte de la saisie que le garde devait protéger.
//
// TypeScript ne pouvait rien dire : un retour ignoré est valide. Ce test lit donc
// les sources, comme les autres tests de ce paquet : chaque appel doit être affecté,
// et les trois sorties du garde (`blocked`, `confirmLeave`, `cancelLeave`) doivent
// être employées dans la même page.

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

var (
	reAppelGarde   = regexp.MustCompile(`useUnsavedGuard\(`)
	reGardeAffecte = regexp.MustCompile(`(?:const|let)\s+(\w+)\s*=\s*useUnsavedGuard\(`)
)

// defautsDeGarde rend ce qui cloche dans une page : un appel dont le retour est
// ignoré, ou une sortie du garde jamais utilisée.
func defautsDeGarde(src string) []string {
	var defauts []string
	appels := len(reAppelGarde.FindAllString(src, -1))
	if appels == 0 {
		return nil
	}
	affectes := reGardeAffecte.FindAllStringSubmatch(src, -1)
	if len(affectes) != appels {
		defauts = append(defauts, "le retour de useUnsavedGuard est ignoré : la navigation est bloquée sans qu'aucune boîte ne le dise")
	}
	for _, m := range affectes {
		for _, sortie := range []string{"blocked", "confirmLeave", "cancelLeave"} {
			if !strings.Contains(src, m[1]+"."+sortie) {
				defauts = append(defauts, "`"+m[1]+"."+sortie+"` n'est jamais employé : la boîte de confirmation est incomplète")
			}
		}
	}
	return defauts
}

func TestChaqueGardeDeNavigationAfficheSaBoite(t *testing.T) {
	var fichiers []string
	for _, dossier := range []string{"pages", "components"} {
		_ = filepath.Walk(filepath.Join("..", "..", "frontend", "src", dossier), func(chemin string, info os.FileInfo, err error) error {
			if err == nil && !info.IsDir() && strings.HasSuffix(chemin, ".tsx") {
				fichiers = append(fichiers, chemin)
			}
			return nil
		})
	}
	if len(fichiers) == 0 {
		t.Fatal("aucune page lue — le test ne peut rien vérifier")
	}
	pagesGardees := 0
	for _, f := range fichiers {
		b, err := os.ReadFile(f)
		if err != nil {
			t.Fatalf("%s : %v", f, err)
		}
		if reAppelGarde.Match(b) {
			pagesGardees++
		}
		for _, d := range defautsDeGarde(string(b)) {
			t.Errorf("%s : %s", f, d)
		}
	}
	if pagesGardees == 0 {
		t.Fatal("aucune page n'emploie useUnsavedGuard — le test ne vérifie plus rien, a-t-il changé de nom ?")
	}
}

// Le contrôle doit pouvoir ÉCHOUER : sans cela, un test vert ne prouve rien.
func TestLeControleDeGardeVoitLeDefaut(t *testing.T) {
	ignore := "  const dirty = x\n  useUnsavedGuard(dirty)\n"
	if len(defautsDeGarde(ignore)) == 0 {
		t.Error("un retour ignoré n'est pas signalé")
	}
	incomplet := "  const guard = useUnsavedGuard(dirty)\n  <ConfirmDialog open={guard.blocked} />\n"
	if len(defautsDeGarde(incomplet)) == 0 {
		t.Error("une boîte sans « quitter » ni « rester » n'est pas signalée")
	}
	complet := "  const guard = useUnsavedGuard(dirty)\n  <C open={guard.blocked} onConfirm={guard.confirmLeave} onCancel={guard.cancelLeave} />\n"
	if d := defautsDeGarde(complet); len(d) != 0 {
		t.Errorf("une page correcte est signalée : %v", d)
	}
}

// # Un formulaire SANS garde (retours sur la 1.6.7-rc3)
//
// Le contrôle ci-dessus ne voit que les pages qui ont déjà un garde. La modification d'une facture,
// la fiche d'un contact et les paramètres n'en avaient aucun : la saisie s'y perdait sans un mot, et
// tout restait vert. Une page de `pages/` qui ouvre un formulaire doit donc avoir le sien.
var reFormulaire = regexp.MustCompile(`\buseForm\s*[<(]`)

// sansGarde : les pages où quitter ne perd rien qu'on veuille garder.
var sansGarde = map[string]string{
	"pages/LoginPage.tsx": "un courriel et un mot de passe : il n'y a rien à enregistrer",
}

// defautsDeFormulaire rend ce qui manque à une page de saisie : le garde, ou le moyen de le faire
// taire une fois la saisie enregistrée — sans quoi il annonce la perte de ce qui vient d'être sauvé.
func defautsDeFormulaire(src string) []string {
	if !reFormulaire.MatchString(src) {
		return nil
	}
	if !reAppelGarde.MatchString(src) {
		return []string{"un formulaire sans useUnsavedGuard : quitter la page perd la saisie sans un mot"}
	}
	if !strings.Contains(src, ".désarmer()") && !strings.Contains(src, "reset(getValues())") {
		return []string{"rien ne fait taire le garde après l'enregistrement (`désarmer()` si l'on quitte la page, `reset(getValues())` si l'on y reste)"}
	}
	return nil
}

func TestChaquePageDeSaisieAUnGarde(t *testing.T) {
	lues := 0
	for chemin, src := range sourcesTS(t) {
		if !strings.HasPrefix(chemin, "pages/") || !reFormulaire.MatchString(src) {
			continue
		}
		lues++
		if _, exemptee := sansGarde[chemin]; exemptee {
			continue
		}
		for _, d := range defautsDeFormulaire(src) {
			t.Errorf("%s : %s", chemin, d)
		}
	}
	if lues < 4 {
		t.Fatalf("%d page(s) de saisie trouvée(s) : le test ne vérifie plus rien, useForm a-t-il changé de nom ?", lues)
	}
}

func TestLeControleDeFormulaireVoitLeDefaut(t *testing.T) {
	const form = "  const { reset } = useForm<A, unknown, B>({})\n"
	const garde = "  const guard = useUnsavedGuard(isDirty)\n"
	if len(defautsDeFormulaire(form)) == 0 {
		t.Error("un formulaire sans garde n'est pas signalé")
	}
	if len(defautsDeFormulaire(form+garde)) == 0 {
		t.Error("un garde que rien ne fait taire n'est pas signalé")
	}
	for _, silence := range []string{"  guard.désarmer()\n", "  reset(getValues())\n"} {
		if d := defautsDeFormulaire(form + garde + silence); len(d) != 0 {
			t.Errorf("une page correcte est signalée : %v", d)
		}
	}
}

// Téléverser ou supprimer le logo fait relire les paramètres, et la relecture réécrivait TOUT le
// formulaire : le nom et l'adresse qu'on venait de taper disparaissaient sans un mot, sans même
// quitter la page — aucun garde ne peut le voir. La relecture ne touche donc pas une saisie en cours.
func TestRelireLesParametresNEffacePasLaSaisie(t *testing.T) {
	src := sourcesTS(t)["pages/SettingsPage.tsx"]
	if !strings.Contains(src, "uploadLogo") || !strings.Contains(src, "reset({") {
		t.Fatal("SettingsPage a changé de forme : ce test ne vérifie plus rien")
	}
	if !regexp.MustCompile(`if \(company && !isDirty\) \{\s*reset\(\{`).MatchString(src) {
		t.Error("le formulaire des paramètres est réécrit même pendant une saisie : ajouter un logo efface ce qui n'est pas enregistré")
	}
}
