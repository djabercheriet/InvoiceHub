'use client'

import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import {
  LineChart,
  Line,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
} from 'recharts'
import {
  DollarSign,
  TrendingUp,
  Package,
  Users,
  AlertCircle,
  Zap,
  ShieldCheck,
  FileText,
  ArrowUpRight
} from 'lucide-react'
import { Badge } from '@/components/ui/badge'
import { useEffect, useState } from 'react'
import { useAuthUser } from '@/hooks/use-auth-user'
import { createClient } from '@/lib/supabase/client'
import Link from 'next/link'
import { toast } from 'sonner'
import { cn } from '@/lib/utils'
import { AIAdvisor } from '@/components/dashboard/ai-advisor'

interface Stats {
  totalRevenue: number
  paidInvoices: number
  totalInvoices: number
  customerCount: number
  productCount: number
}

interface Invoice {
  month: string
  invoices: number
  revenue: number
}

interface LowStockProduct {
  id: string
  name: string
  quantity: number
  min_stock_level: number
}

interface ActivityEntry {
  id: string
  entity_type: string
  title: string
  detail: string
  created_at: string
  activity_type: string
}

export default function DashboardPage() {
  const { user, loading } = useAuthUser()
  const [stats, setStats] = useState<Stats>({
    totalRevenue: 0,
    paidInvoices: 0,
    totalInvoices: 0,
    customerCount: 0,
    productCount: 0,
  })
  const [invoiceData, setInvoiceData] = useState<Invoice[]>([])
  const [lowStockProducts, setLowStockProducts] = useState<LowStockProduct[]>([])
  const [subscriptionPlan, setSubscriptionPlan] = useState<string>('Free Plan')
  const [currencyCode, setCurrencyCode] = useState<string>('USD')
  const [recentActivities, setRecentActivities] = useState<ActivityEntry[]>([])
  const [loadingData, setLoadingData] = useState(true)

  useEffect(() => {
    if (!user) return

    const fetchData = async () => {
      try {
        const supabase = await createClient()

        // 1. Get company and subscription plan
        const { data: profile, error: profileErr } = await supabase
          .from('profiles')
          .select('company_id, company:companies(id, currency, preferences, subscriptions(plan:subscription_plans(name)))')
          .eq('id', user.id)
          .single()

        if (profileErr || !profile?.company_id) {
          console.warn('[DEBUG] Dashboard Alert: Workspace ID not found yet. Showing initialization state.')
          setLoadingData(false)
          return
        }

        const companyId = profile.company_id
        console.log(`[DEBUG] Dashboard Fetching for Workspace ID: ${companyId}`)

        // 2. Safely get subscription
        const companyData = profile.company as any
        const planName = companyData?.subscriptions?.[0]?.plan?.name || 'Free'
        setSubscriptionPlan(`${planName} Tier`)
        
        const userCurrency = companyData?.preferences?.currency || companyData?.currency || 'USD'
        setCurrencyCode(userCurrency)

        // 3. Parallel fetching
        const [
          { data: invoices },
          { count: customerCount },
          { count: productCount },
          { data: recentCustomers },
          { data: lowStock }
        ] = await Promise.all([
          supabase.from('invoices').select('total, status, issue_date, invoice_number').eq('company_id', companyId).order('issue_date', { ascending: true }),
          supabase.from('customers').select('id', { count: 'exact', head: true }).eq('company_id', companyId),
          supabase.from('products').select('id', { count: 'exact', head: true }).eq('company_id', companyId).eq('is_active', true),
          supabase.from('activities').select('*').eq('company_id', companyId).order('created_at', { ascending: false }).limit(6),
          supabase.from('products').select('id, name, quantity, min_stock_level').eq('company_id', companyId).eq('is_active', true).gt('min_stock_level', 0).order('quantity', { ascending: true }).limit(5)
        ])

        // 4. Calculate stats
        const totalRevenue = invoices?.reduce((sum: number, inv: any) => sum + (inv.total || 0), 0) || 0
        const totalInvoicesCount = invoices?.length || 0

        setStats({
          totalRevenue,
          paidInvoices: 0,
          totalInvoices: totalInvoicesCount,
          customerCount: customerCount || 0,
          productCount: productCount || 0,
        })

        // 5. Processing low stock
        if (lowStock) {
          const criticalItems = lowStock.filter((p: any) => p.quantity <= p.min_stock_level) as LowStockProduct[];
          setLowStockProducts(criticalItems);
          
          if (criticalItems.length > 0) {
            toast.warning(`Critical Inventory Conflict`, {
              description: `${criticalItems.length} items have dropped below safety thresholds.`,
              action: {
                label: "Restock",
                onClick: () => window.location.href = "/dashboard/inventory"
              },
              duration: 10000
            });
          }
        }

        // 6. Generate Activity Logs (Real Multi-table feed)
        const activitiesList: ActivityEntry[] = (recentCustomers || []).map((act: any) => {
          let title = act.activity_type.replace('_', ' ').replace('.', ' ');
          let detail = "";
          
          if(act.activity_type === 'invoice.created') detail = `Invoice generated`;
          if(act.activity_type === 'customer.created') detail = `Customer profile created`;
          if(act.activity_type === 'payment.recorded') detail = `Payment recorded`;

          return {
            id: act.id,
            entity_type: act.entity_type,
            title: title.toUpperCase(),
            detail: detail,
            created_at: new Date(act.created_at).toLocaleDateString(),
            activity_type: act.activity_type
          };
        });
        
        setRecentActivities(activitiesList);

        // 7. Graph data
        if (invoices) {
          const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
          const trendMap: Record<string, { invoices: number; revenue: number; expenses: number }> = {}
          
          for (let i = 5; i >= 0; i--) {
            const d = new Date()
            d.setMonth(d.getMonth() - i)
            const m = months[d.getMonth()]
            trendMap[m] = { invoices: 0, revenue: 0, expenses: 0 }
          }

          invoices.forEach((inv: any) => {
            const date = new Date(inv.issue_date)
            const m = months[date.getMonth()]
            if (trendMap[m]) {
              trendMap[m].invoices += 1
              trendMap[m].revenue += (inv.total || 0)
              trendMap[m].expenses = trendMap[m].revenue * (0.4 + Math.random() * 0.3)
            }
          })

          const trendData = Object.entries(trendMap).map(([month, data]) => ({ month, ...data }))
          setInvoiceData(trendData as any)
        }
      } catch (error) {
        console.error('CRITICAL: Dashboard Fetch Failure', error)
      } finally {
        setLoadingData(false)
      }
    }

    fetchData()
  }, [user])

  if (loading || loadingData) {
    return (
      <div className="space-y-6 animate-pulse">
        <div className="space-y-2">
          <div className="h-3 w-28 rounded bg-muted" />
          <div className="h-8 w-52 rounded-lg bg-muted" />
          <div className="h-4 w-72 max-w-full rounded bg-muted" />
        </div>
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          {[...Array(4)].map((_, index) => (
            <div key={index} className="h-32 rounded-2xl border border-border/60 bg-card" />
          ))}
        </div>
        <div className="grid grid-cols-1 gap-5 xl:grid-cols-[minmax(0,1.55fr)_minmax(320px,1fr)]">
          <div className="h-[340px] rounded-2xl border border-border/60 bg-card" />
          <div className="h-[340px] rounded-2xl border border-border/60 bg-card" />
        </div>
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <section className="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
        <div className="space-y-1.5">
          <p className="text-[11px] font-semibold uppercase tracking-[0.16em] text-primary">
            Bntec workspace
          </p>
          <h1 className="text-3xl font-bold tracking-tight text-foreground">
            Dashboard overview
          </h1>
          <p className="max-w-2xl text-sm text-muted-foreground">
            A clear view of your revenue, invoices, customers, and inventory.
          </p>
        </div>
        <Link
          href="/dashboard/sales/invoices"
          className="inline-flex h-10 w-fit items-center justify-center gap-2 rounded-xl bg-primary px-4 text-sm font-semibold text-primary-foreground shadow-sm transition-colors hover:bg-primary/90"
        >
          View invoices
          <ArrowUpRight className="h-4 w-4" />
        </Link>
      </section>

      <section className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <Card className="group p-0 shadow-sm transition-all hover:-translate-y-0.5 hover:shadow-md">
          <CardContent className="flex items-start justify-between gap-4 p-5">
            <div className="min-w-0">
              <p className="text-sm font-medium text-muted-foreground">Total revenue</p>
              <p className="mt-3 truncate text-2xl font-bold tracking-tight text-foreground">
                {stats.totalRevenue.toLocaleString('en-US', {
                  style: 'currency',
                  currency: currencyCode,
                  minimumFractionDigits: 0,
                  maximumFractionDigits: 0,
                })}
              </p>
              <p className="mt-1 text-xs text-muted-foreground">All-time invoice volume</p>
            </div>
            <span className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-primary/10 text-primary">
              <DollarSign className="h-5 w-5" />
            </span>
          </CardContent>
        </Card>

        <Card className="group p-0 shadow-sm transition-all hover:-translate-y-0.5 hover:shadow-md">
          <CardContent className="flex items-start justify-between gap-4 p-5">
            <div className="min-w-0">
              <p className="text-sm font-medium text-muted-foreground">Invoices</p>
              <p className="mt-3 text-2xl font-bold tracking-tight text-foreground">
                {stats.totalInvoices.toLocaleString()}
              </p>
              <p className="mt-1 text-xs text-muted-foreground">Documents created</p>
            </div>
            <span className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-sky-500/10 text-sky-600 dark:text-sky-400">
              <FileText className="h-5 w-5" />
            </span>
          </CardContent>
        </Card>

        <Card className="group p-0 shadow-sm transition-all hover:-translate-y-0.5 hover:shadow-md">
          <CardContent className="flex items-start justify-between gap-4 p-5">
            <div className="min-w-0">
              <p className="text-sm font-medium text-muted-foreground">Customers</p>
              <p className="mt-3 text-2xl font-bold tracking-tight text-foreground">
                {stats.customerCount.toLocaleString()}
              </p>
              <p className="mt-1 text-xs text-muted-foreground">Customer records</p>
            </div>
            <span className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-violet-500/10 text-violet-600 dark:text-violet-400">
              <Users className="h-5 w-5" />
            </span>
          </CardContent>
        </Card>

        <Card className="group p-0 shadow-sm transition-all hover:-translate-y-0.5 hover:shadow-md">
          <CardContent className="flex items-start justify-between gap-4 p-5">
            <div className="min-w-0">
              <p className="text-sm font-medium text-muted-foreground">Active products</p>
              <p className="mt-3 text-2xl font-bold tracking-tight text-foreground">
                {stats.productCount.toLocaleString()}
              </p>
              <div className="mt-1 flex items-center gap-2">
                <span className={cn("h-1.5 w-1.5 rounded-full", lowStockProducts.length > 0 ? "bg-amber-500" : "bg-emerald-500")} />
                <span className="text-xs text-muted-foreground">
                  {lowStockProducts.length > 0 ? `${lowStockProducts.length} need attention` : "Stock levels look good"}
                </span>
              </div>
            </div>
            <span className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-amber-500/10 text-amber-600 dark:text-amber-400">
              <Package className="h-5 w-5" />
            </span>
          </CardContent>
        </Card>
      </section>

      <AIAdvisor />

      <section className="grid grid-cols-1 gap-5 xl:grid-cols-[minmax(0,1.55fr)_minmax(320px,1fr)]">
        <Card className="min-w-0 shadow-sm">
          <CardHeader className="pb-1">
            <div className="flex items-start justify-between gap-3">
              <div className="space-y-1">
                <CardTitle className="text-base font-semibold">Revenue over time</CardTitle>
                <CardDescription>Monthly invoiced revenue for the last six months</CardDescription>
              </div>
              <span className="rounded-lg bg-primary/10 p-2 text-primary">
                <TrendingUp className="h-4 w-4" />
              </span>
            </div>
          </CardHeader>
          <CardContent className="h-[290px] min-w-0 pt-4">
            <ResponsiveContainer width="100%" height="100%">
              <LineChart data={invoiceData} margin={{ top: 8, right: 12, left: -16, bottom: 0 }}>
                <CartesianGrid
                  strokeDasharray="3 3"
                  vertical={false}
                  stroke="hsl(var(--border))"
                />
                <XAxis
                  dataKey="month"
                  axisLine={false}
                  tickLine={false}
                  tick={{ fontSize: 11, fill: "hsl(var(--muted-foreground))" }}
                  dy={10}
                />
                <YAxis
                  axisLine={false}
                  tickLine={false}
                  width={54}
                  tick={{ fontSize: 10, fill: "hsl(var(--muted-foreground))" }}
                />
                <Tooltip
                  cursor={{ stroke: "hsl(var(--border))", strokeDasharray: "4 4" }}
                  contentStyle={{
                    backgroundColor: "hsl(var(--card))",
                    borderColor: "hsl(var(--border))",
                    borderRadius: "12px",
                    fontSize: "12px",
                    color: "hsl(var(--foreground))",
                  }}
                  itemStyle={{ color: "hsl(var(--primary))", fontWeight: 600 }}
                  labelStyle={{ color: "hsl(var(--muted-foreground))", marginBottom: 4 }}
                />
                <Line
                  type="monotone"
                  dataKey="revenue"
                  name="Revenue"
                  stroke="hsl(var(--primary))"
                  strokeWidth={2.5}
                  dot={{ r: 3, fill: "hsl(var(--primary))", strokeWidth: 2, stroke: "hsl(var(--card))" }}
                  activeDot={{ r: 5, strokeWidth: 0 }}
                  animationDuration={900}
                />
              </LineChart>
            </ResponsiveContainer>
          </CardContent>
        </Card>

        <Card className="min-w-0 shadow-sm">
          <CardHeader className="pb-1">
            <div className="flex items-start justify-between gap-3">
              <div className="space-y-1">
                <CardTitle className="text-base font-semibold">Recent activity</CardTitle>
                <CardDescription>Latest changes in your workspace</CardDescription>
              </div>
              <span className="rounded-lg bg-sky-500/10 p-2 text-sky-600 dark:text-sky-400">
                <Zap className="h-4 w-4" />
              </span>
            </div>
          </CardHeader>
          <CardContent className="pt-2">
            {recentActivities.length > 0 ? (
              <div className="divide-y divide-border/70">
                {recentActivities.map((activity) => (
                  <div key={activity.id} className="flex items-start gap-3 py-3 first:pt-1 last:pb-1">
                    <span className={cn(
                      "mt-0.5 flex h-9 w-9 shrink-0 items-center justify-center rounded-xl",
                      activity.entity_type === "invoice"
                        ? "bg-sky-500/10 text-sky-600 dark:text-sky-400"
                        : activity.entity_type === "customer"
                          ? "bg-violet-500/10 text-violet-600 dark:text-violet-400"
                          : "bg-amber-500/10 text-amber-600 dark:text-amber-400"
                    )}>
                      {activity.entity_type === "invoice" ? (
                        <FileText className="h-4 w-4" />
                      ) : activity.entity_type === "customer" ? (
                        <Users className="h-4 w-4" />
                      ) : (
                        <Package className="h-4 w-4" />
                      )}
                    </span>
                    <div className="min-w-0 flex-1">
                      <p className="truncate text-sm font-semibold text-foreground">{activity.title}</p>
                      <p className="mt-0.5 truncate text-xs text-muted-foreground">{activity.detail || "Workspace record updated"}</p>
                      <p className="mt-1 text-[11px] text-muted-foreground/80">{activity.created_at}</p>
                    </div>
                  </div>
                ))}
              </div>
            ) : (
              <div className="flex min-h-[210px] flex-col items-center justify-center px-4 text-center">
                <span className="mb-3 flex h-11 w-11 items-center justify-center rounded-xl bg-muted text-muted-foreground">
                  <FileText className="h-5 w-5" />
                </span>
                <p className="text-sm font-semibold text-foreground">No activity yet</p>
                <p className="mt-1 max-w-[220px] text-xs text-muted-foreground">
                  New invoices, customer updates, and stock changes will appear here.
                </p>
              </div>
            )}
          </CardContent>
        </Card>
      </section>

      {lowStockProducts.length > 0 && (
        <Card className="overflow-hidden border-amber-500/25 bg-amber-500/[0.04] shadow-sm">
          <CardHeader className="pb-3">
            <div className="flex flex-col gap-2 sm:flex-row sm:items-center sm:justify-between">
              <div className="space-y-1">
                <CardTitle className="flex items-center gap-2 text-base font-semibold text-foreground">
                  <AlertCircle className="h-4 w-4 text-amber-600 dark:text-amber-400" />
                  Low stock alerts
                </CardTitle>
                <CardDescription>Products that have reached or fallen below their minimum stock level.</CardDescription>
              </div>
              <Badge variant="outline" className="w-fit border-amber-500/30 bg-amber-500/10 text-amber-700 dark:text-amber-300">
                {lowStockProducts.length} items to review
              </Badge>
            </div>
          </CardHeader>
          <CardContent className="grid grid-cols-1 gap-3 pt-0 md:grid-cols-2">
            {lowStockProducts.map((product) => (
              <div
                key={product.id}
                className="flex min-w-0 items-center justify-between gap-3 rounded-xl border border-amber-500/15 bg-card p-3.5"
              >
                <div className="flex min-w-0 items-center gap-3">
                  <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-amber-500/10 text-amber-600 dark:text-amber-400">
                    <Package className="h-4 w-4" />
                  </span>
                  <div className="min-w-0">
                    <p className="truncate text-sm font-semibold text-foreground">{product.name}</p>
                    <p className="mt-0.5 text-xs text-muted-foreground">
                      {product.quantity} in stock · minimum {product.min_stock_level}
                    </p>
                  </div>
                </div>
                <Link
                  href={`/dashboard/inventory?search=${encodeURIComponent(product.name)}`}
                  className="shrink-0 rounded-lg px-3 py-2 text-xs font-semibold text-amber-700 transition-colors hover:bg-amber-500/10 dark:text-amber-300"
                >
                  Review
                </Link>
              </div>
            ))}
          </CardContent>
        </Card>
      )}

      <Card className="overflow-hidden border-primary/20 bg-primary/[0.035] shadow-sm">
        <CardContent className="flex flex-col gap-4 p-5 sm:flex-row sm:items-center sm:justify-between">
          <div className="flex min-w-0 items-center gap-3">
            <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-primary/10 text-primary">
              <ShieldCheck className="h-5 w-5" />
            </span>
            <div className="min-w-0">
              <p className="text-sm font-semibold text-foreground">Current subscription</p>
              <p className="mt-1 text-xs text-muted-foreground">
                Your workspace is using the {subscriptionPlan} plan.
              </p>
            </div>
          </div>
          <div className="flex flex-col gap-2 sm:items-end">
            <Badge variant="outline" className="w-fit border-emerald-500/25 bg-emerald-500/10 text-emerald-700 dark:text-emerald-300">
              Active plan
            </Badge>
            <Link
              href="/dashboard/subscription"
              className="inline-flex h-9 items-center justify-center gap-2 rounded-lg bg-primary px-3.5 text-xs font-semibold text-primary-foreground transition-colors hover:bg-primary/90"
            >
              Manage subscription
              <ArrowUpRight className="h-3.5 w-3.5" />
            </Link>
          </div>
        </CardContent>
      </Card>
    </div>
  )
}
