package main

// Où joindre le serveur que le lanceur a lancé.
//
// Le serveur n'écoute que sur la boucle locale, en HTTP : il n'y a plus ni TLS ni adresse d'écoute
// réglable (1.6.6), donc plus rien à chercher. Avant, ce fichier sondait plusieurs adresses (hôte
// précis, https d'abord si un certificat était configuré) parce que le serveur pouvait servir en TLS ;
// ce chemin est supprimé avec le TLS.

import (
	"context"
	"net/http"
	"strconv"
	"time"
)

// adresseDuServeur est l'adresse de base du serveur local, sans barre finale.
func adresseDuServeur(cfg *config) string {
	return urlLocale(cfg.Port)
}

// urlLocale compose « http://localhost:<port> » à partir du port RELU EN ENTIER.
//
// Le port vient de config.json ou du formulaire de l'assistant : une saisie. Il est déjà validé à l'entrée
// (portValide), mais composer l'URL avec la chaîne laissait la saisie atteindre une requête HTTP (CodeQL
// go/request-forgery, deux alertes critiques). Relu en entier, seul un nombre de 1 à 65535 peut l'atteindre,
// et le nom d'hôte est fixe : la requête ne peut viser que cette machine.
//
// Un port illisible retombe sur 8000 plutôt que de composer une URL avec : cela ne peut pas arriver —
// loadConfig et l'assistant refusent tout autre port —, et c'est le port par défaut du produit.
func urlLocale(port string) string {
	n, err := strconv.Atoi(port)
	if err != nil || n <= 0 || n > 65535 {
		n = 8000
	}
	return "http://localhost:" + strconv.Itoa(n)
}

// serveurJoignable rend l'adresse à laquelle le serveur répond maintenant, ou faux.
func serveurJoignable(cfg *config) (string, bool) {
	base := adresseDuServeur(cfg)
	if isServerRunning(base, &http.Client{Timeout: 2 * time.Second}) {
		return base, true
	}
	return "", false
}

// joindreServeur attend que le serveur réponde et rend son adresse.
func joindreServeur(ctx context.Context, cfg *config) (string, error) {
	tick := time.NewTicker(300 * time.Millisecond)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return "", ctx.Err()
		case <-tick.C:
			if base, ok := serveurJoignable(cfg); ok {
				return base, nil
			}
		}
	}
}
