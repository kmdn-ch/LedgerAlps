// Package journal assainit ce qui part dans le journal du serveur.
//
// Le journal (server.log) est lu par l'exploitant pour comprendre un incident. Une valeur venue d'une
// requête — un identifiant d'URL, le texte d'une erreur qui la reprend — peut contenir un retour à la
// ligne : écrite telle quelle, elle fabrique une fausse ligne qui a l'air d'avoir été écrite par le
// serveur (CodeQL go/log-injection, CWE-117).
package journal

import (
	"fmt"
	"strings"
)

// Sur rend v en texte, retours à la ligne et retours chariot échappés (« \n », « \r ») : la valeur
// reste lisible, mais tient sur la ligne du journal qui l'annonce.
func Sur(v any) string {
	s := fmt.Sprint(v)
	s = strings.ReplaceAll(s, "\r", `\r`)
	s = strings.ReplaceAll(s, "\n", `\n`)
	return s
}
