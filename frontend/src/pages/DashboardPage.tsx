// LedgerAlps — Tableau de bord

import { useQuery } from '@tanstack/react-query'
import { Link } from 'react-router-dom'
import {
  FileText, Users, TrendingUp, AlertCircle,
  ArrowRight, Plus,
} from 'lucide-react'
import {
  AreaChart, Area, XAxis, YAxis, Tooltip,
  ResponsiveContainer, CartesianGrid,
} from 'recharts'
import { invoicesApi, statsApi } from '@/api/client'
import { PageHeader, StatCard, StatusBadge, LoadingSpinner } from '@/components/ui'
import { RevenuePanel } from '@/components/dashboard/RevenuePanel'
import { OnboardingPanel } from '@/components/dashboard/OnboardingPanel'
import { useCanWrite } from '@/hooks/usePermissions'
import { formatCHF, formatDate, isOverdue, dateLocale } from '@/utils'
import { useT, useLangue } from '@/i18n/useT'
import { localeIntl } from '@/i18n'
import type { Invoice } from '@/types'

// Format "YYYY-MM" → libellé court du mois, dans la langue de l'interface
function shortMonth(yyyyMM: string, loc: string): string {
  const [y, m] = yyyyMM.split('-').map(Number)
  const d = new Date(y, m - 1, 1)
  return d.toLocaleDateString(loc, { month: 'short' })
    .replace('.', '')
    .replace(/^./, s => s.toUpperCase())
}

export function DashboardPage() {
  const t = useT()
  const langue = useLangue()
  const peutEcrire = useCanWrite()
  const { data: invoices = [], isLoading: invLoading } = useQuery<Invoice[]>({
    queryKey: ['invoices', 'all'],
    queryFn:  () => invoicesApi.list().then(r => r.data.items as Invoice[]),
  })

  const { data: stats } = useQuery({
    queryKey: ['stats'],
    queryFn:  () => statsApi.get().then(r => r.data),
  })

  // Les créances viennent du SERVEUR, qui les calcule sur toutes les factures, nettes des versements
  // et des notes de crédit émises. Elles étaient sommées ici sur la première page de vingt
  // factures — offres et avoirs envoyés compris : un avoir de 300 s'ajoutait aux créances au lieu
  // de les réduire (audit croisé Gemini, HIGH-22).
  const totalDue = parseFloat(stats?.invoices?.total_receivable ?? '')
  const totalOverdue = parseFloat(stats?.invoices?.total_overdue ?? '')

  const recentInvoices = [...invoices]
    .sort((a, b) => b.issue_date.localeCompare(a.issue_date))
    .slice(0, 5)

  // Real chart data from stats API
  const chartData = (stats?.monthly_revenue ?? []).map((p: { month: string; total: number; paid: number }) => ({
    month: shortMonth(p.month, localeIntl(langue)),
    ca:    p.total,
    paid:  p.paid,
  }))

  const hasChartData = chartData.some((p: { ca: number }) => p.ca > 0)

  return (
    <div>
      <PageHeader
        title={t('nav.tableauDeBord')}
        aide={t('aide.tableauDeBord')}
        subtitle={t('tb.aujourdhui', { date: formatDate(dateLocale()) })}
        actions={peutEcrire ? (
          <Link to="/invoices/new" className="btn-primary">
            <Plus size={15} />
            {t('fact.nouvelleFacture')}
          </Link>
        ) : undefined}
      />

      {/* La mise en route passe AVANT les indicateurs : tant qu'elle n'est pas
          faite, ces quatre compteurs à zéro n'apprennent rien, et ce qui manque
          empêche une facture d'être acceptée. Elle disparaît d'elle-même. */}
      <OnboardingPanel />

      {/* Stats */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4 mb-6">
        <StatCard
          label={t('tb.creancesOuvertes')}
          value={isFinite(totalDue) ? formatCHF(totalDue) : '—'}
          icon={<TrendingUp size={18} />}
          accent={totalDue > 0}
        />
        <StatCard
          label={t('tb.enRetard')}
          value={isFinite(totalOverdue) ? formatCHF(totalOverdue) : '—'}
          icon={<AlertCircle size={18} />}
        />
        <StatCard
          label={t('tb.facturesCeMois')}
          value={String(invoices.filter(i =>
            i.issue_date.startsWith(dateLocale().slice(0, 7))
          ).length)}
          icon={<FileText size={18} />}
        />
        <StatCard
          label={t('tb.clientsActifs')}
          value={String(stats?.contacts?.customers ?? '—')}
          icon={<Users size={18} />}
        />
      </div>

      {/* Le chiffre d'affaires détaillé, sous les indicateurs et au-dessus de la
          courbe : la courbe donne la tendance, ce tableau donne les montants —
          et c'est le montant qu'on vient chercher au moment de déclarer. */}
      <div className="mb-6">
        <RevenuePanel />
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        {/* Graphique CA réel */}
        <div className="lg:col-span-2 card">
          <div className="card-header">
            <h2 className="text-sm font-semibold text-alpine-800">
              {t('tb.caSixMois')}
            </h2>
          </div>
          <div className="card-body">
            {hasChartData ? (
              <ResponsiveContainer width="100%" height={220}>
                <AreaChart data={chartData} margin={{ top: 4, right: 4, left: 0, bottom: 0 }}>
                  <defs>
                    <linearGradient id="gradCA" x1="0" y1="0" x2="0" y2="1">
                      <stop offset="5%"  stopColor="#334e68" stopOpacity={0.15} />
                      <stop offset="95%" stopColor="#334e68" stopOpacity={0} />
                    </linearGradient>
                    <linearGradient id="gradPaid" x1="0" y1="0" x2="0" y2="1">
                      <stop offset="5%"  stopColor="#f97316" stopOpacity={0.15} />
                      <stop offset="95%" stopColor="#f97316" stopOpacity={0} />
                    </linearGradient>
                  </defs>
                  <CartesianGrid strokeDasharray="3 3" stroke="#e2e8f0" />
                  <XAxis dataKey="month" tick={{ fontSize: 11, fill: '#627d98' }} axisLine={false} tickLine={false} />
                  <YAxis tick={{ fontSize: 11, fill: '#627d98' }} axisLine={false} tickLine={false}
                         tickFormatter={v => v >= 1000 ? `${(v/1000).toFixed(0)}k` : String(v)} />
                  <Tooltip
                    contentStyle={{ fontSize: 12, borderRadius: 8, border: '1px solid #d9e2ec' }}
                    formatter={(v, name) => {
                      const montant = Array.isArray(v) ? v[0] : v
                      return [
                        formatCHF(montant ?? 0),
                        t(name === 'ca' ? 'ca.colFacture' : 'ca.colEncaisse'),
                      ]
                    }}
                  />
                  <Area type="monotone" dataKey="ca"   stroke="#334e68" strokeWidth={2}
                        fill="url(#gradCA)"   dot={false} />
                  <Area type="monotone" dataKey="paid" stroke="#f97316" strokeWidth={2}
                        fill="url(#gradPaid)" dot={false} />
                </AreaChart>
              </ResponsiveContainer>
            ) : (
              <div className="h-[220px] flex flex-col items-center justify-center text-alpine-400">
                <TrendingUp size={32} className="mb-2 opacity-30" />
                <p className="text-sm">{t('tb.aucuneDonnee')}</p>
                <p className="text-xs mt-1">{t('tb.graphiqueApres')}</p>
              </div>
            )}
          </div>
        </div>

        {/* Factures récentes */}
        <div className="card">
          <div className="card-header">
            <h2 className="text-sm font-semibold text-alpine-800">{t('tb.facturesRecentes')}</h2>
            <Link to="/invoices" className="text-xs text-accent-600 hover:text-accent-700
                                            flex items-center gap-1">
              {t('tb.voirTout')} <ArrowRight size={12} />
            </Link>
          </div>
          <div className="divide-y divide-alpine-100">
            {invLoading && <LoadingSpinner />}
            {recentInvoices.map(inv => (
              <Link
                key={inv.id}
                to={`/invoices/${inv.id}`}
                className="flex items-center justify-between px-4 py-3
                           hover:bg-alpine-50 transition-colors"
              >
                <div className="min-w-0">
                  <div className="text-sm font-medium text-alpine-800 truncate">
                    {inv.invoice_number}
                  </div>
                  <div className="text-xs text-alpine-400">{formatDate(inv.issue_date)}</div>
                </div>
                <div className="text-right ml-2 flex-shrink-0">
                  <div className="text-sm font-medium font-mono tabular-nums text-alpine-900">
                    {formatCHF(inv.total_amount)}
                  </div>
                  <StatusBadge status={inv.status} overdue={isOverdue(inv)} />
                </div>
              </Link>
            ))}
            {!invLoading && recentInvoices.length === 0 && (
              <p className="text-sm text-alpine-400 text-center py-8">{t('fact.aucuneFacture')}</p>
            )}
          </div>
        </div>
      </div>
    </div>
  )
}
