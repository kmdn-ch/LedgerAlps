// LedgerAlps — État passif de la dernière version publiée (branche main).
//
// Une seule requête GET partagée en cache entre l'écran de connexion, la barre
// latérale, la bannière de conformité et le diagnostic. Aucune action, aucun
// rafraîchissement forcé : le serveur interroge au plus une fois par 24 h
// l'API publique GitHub `releases/latest` (uniquement les releases finales).

import { useQuery } from '@tanstack/react-query'
import { updateApi, type UpdateCheckResult } from '@/api/client'

export function useUpdateStatus() {
  return useQuery<UpdateCheckResult>({
    queryKey: ['update-check'],
    queryFn: () => updateApi.check().then((r) => r.data),
    staleTime: 6 * 60 * 60 * 1000,
    retry: false,
  })
}
