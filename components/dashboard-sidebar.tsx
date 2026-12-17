"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import {
  BarChart3,
  Package,
  FileText,
  Settings,
  LogOut,
  ShieldCheck,
  ChevronLeft,
  ChevronDown,
  LayoutDashboard,
  ShoppingBag,
  Zap,
  X,
} from "lucide-react";
import { cn } from "@/lib/utils";
import { Button } from "@/components/ui/button";
import { LanguageSwitcher } from "@/components/language-switcher";
import { useTranslations } from "next-intl";

interface SidebarProps {
  isSuperAdmin: boolean;
  signOutAction: () => Promise<void>;
  mobileOpen: boolean;
  onMobileClose: () => void;
}

interface SidebarNavItemProps {
  item: any;
  pathname: string;
  isCollapsed: boolean;
  onExpand: () => void;
  onNavigate: () => void;
}

const normalizePath = (path: string) => path.replace(/^\/(ar|en|fr)(?=\/)/, "");

const pathMatches = (pathname: string, href?: string) =>
  Boolean(href && (pathname === href || (href !== "/dashboard" && pathname.startsWith(`${href}/`))));

function SidebarNavItem({
  item,
  pathname,
  isCollapsed,
  onExpand,
  onNavigate,
}: SidebarNavItemProps) {
  const hasSubItems = Array.isArray(item.items) && item.items.length > 0;
  const activeChild = hasSubItems && item.items.some((sub: any) => pathMatches(pathname, sub.href));
  const isActive = pathMatches(pathname, item.href) || Boolean(activeChild);
  const [isOpen, setIsOpen] = useState(Boolean(isActive));

  useEffect(() => {
    if (isActive) setIsOpen(true);
  }, [isActive]);

  if (!hasSubItems) {
    const active = pathMatches(pathname, item.href);

    return (
      <Link
        href={item.href}
        onClick={onNavigate}
        aria-current={active ? "page" : undefined}
        title={isCollapsed ? item.label : undefined}
        className={cn(
          "group/nav flex min-h-10 items-center gap-3 rounded-xl px-3 py-2.5 text-sm transition-colors duration-200",
          active
            ? "bg-primary/10 font-semibold text-primary"
            : "text-muted-foreground hover:bg-secondary hover:text-foreground",
          isCollapsed && "justify-center px-2"
        )}
      >
        <item.icon className={cn("h-[18px] w-[18px] shrink-0", active ? "text-primary" : "group-hover/nav:text-foreground")} />
        {!isCollapsed && <span className="truncate">{item.label}</span>}
        {active && !isCollapsed && <span className="ms-auto h-1.5 w-1.5 rounded-full bg-primary" />}
      </Link>
    );
  }

  return (
    <div className="space-y-1">
      <button
        type="button"
        onClick={() => {
          if (isCollapsed) {
            setIsOpen(true);
            onExpand();
          } else {
            setIsOpen((open) => !open);
          }
        }}
        aria-expanded={isOpen}
        title={isCollapsed ? item.label : undefined}
        className={cn(
          "group/nav flex min-h-10 w-full items-center justify-between gap-3 rounded-xl px-3 py-2.5 text-sm transition-colors duration-200",
          isActive
            ? "font-semibold text-foreground"
            : "text-muted-foreground hover:bg-secondary hover:text-foreground",
          isCollapsed && "justify-center px-2"
        )}
      >
        <span className="flex min-w-0 items-center gap-3">
          <item.icon className={cn("h-[18px] w-[18px] shrink-0", isActive ? "text-primary" : "group-hover/nav:text-foreground")} />
          {!isCollapsed && <span className="truncate">{item.label}</span>}
        </span>
        {!isCollapsed && (
          <ChevronDown className={cn("h-4 w-4 shrink-0 text-muted-foreground/60 transition-transform", isOpen && "rotate-180")} />
        )}
      </button>

      {!isCollapsed && isOpen && (
        <div className="ms-6 space-y-1 border-s border-border/70 ps-3 pb-1">
          {item.items.map((sub: any) => {
            const subActive = pathMatches(pathname, sub.href);

            return (
              <Link
                key={sub.href}
                href={sub.href}
                onClick={onNavigate}
                aria-current={subActive ? "page" : undefined}
                className={cn(
                  "flex min-h-9 items-center rounded-lg px-3 text-[13px] transition-colors",
                  subActive
                    ? "bg-primary/10 font-semibold text-primary"
                    : "text-muted-foreground hover:bg-secondary/80 hover:text-foreground"
                )}
              >
                <span className="truncate">{sub.label}</span>
              </Link>
            );
          })}
        </div>
      )}
    </div>
  );
}

export function DashboardSidebar({
  isSuperAdmin,
  signOutAction,
  mobileOpen,
  onMobileClose,
}: SidebarProps) {
  const [isCollapsed, setIsCollapsed] = useState(false);
  const pathname = normalizePath(usePathname() ?? "");
  const t = useTranslations("Navigation");

  const navItems: any[] = [
    { href: "/dashboard", icon: LayoutDashboard, label: t("dashboard") },
    {
      label: "Sales",
      icon: ShoppingBag,
      items: [
        { href: "/dashboard/sales/quotes", label: "Quotes & Proposals" },
        { href: "/dashboard/sales/invoices", label: t("invoices") },
        { href: "/dashboard/sales/customers", label: t("customers") },
      ],
    },
    {
      label: "Inventory",
      icon: Package,
      items: [
        { href: "/dashboard/inventory", label: "Products Master" },
        { href: "/dashboard/inventory/categories", label: "Categories" },
        { href: "/dashboard/inventory/movements", label: "Stock Movements" },
        { href: "/dashboard/inventory/suppliers", label: "Suppliers" },
        { href: "/dashboard/inventory/purchase-orders", label: "Purchase Orders" },
      ],
    },
    {
      label: "Finance",
      icon: BarChart3,
      items: [
        { href: "/dashboard/finance", label: "Overview & P&L" },
        { href: "/dashboard/finance/transactions", label: "Transactions" },
        { href: "/dashboard/finance/expenses", label: "Expenses" },
      ],
    },
    {
      label: "Operations",
      icon: Zap,
      items: [{ href: "/dashboard/automation", label: "Workflows & Automation" }],
    },
    {
      label: "Reports",
      icon: FileText,
      items: [
        { href: "/dashboard/reports/sales", label: "Sales Reports" },
        { href: "/dashboard/reports/inventory", label: "Inventory Reports" },
      ],
    },
    { href: "/dashboard/settings", icon: Settings, label: t("settings") },
  ];

  return (
    <aside
      className={cn(
        "dashboard-sidebar fixed inset-y-0 start-0 z-50 flex h-dvh w-[280px] shrink-0 flex-col border-e border-border/80 bg-card shadow-2xl shadow-slate-950/5 transition-all duration-300 lg:sticky lg:z-20 lg:shadow-none",
        isCollapsed ? "lg:w-[76px]" : "lg:w-[264px]",
        mobileOpen ? "translate-x-0" : "-translate-x-full rtl:translate-x-full lg:translate-x-0"
      )}
    >
      <div className="flex h-[76px] shrink-0 items-center justify-between border-b border-border/70 px-5">
        <Link href="/dashboard" onClick={onMobileClose} className="flex min-w-0 items-center gap-3">
          <span className="flex h-10 w-10 shrink-0 items-center justify-center overflow-hidden rounded-xl bg-primary/10 ring-1 ring-primary/15">
            <img src="/Icon.png" alt="Bntec" className="h-full w-full object-cover" />
          </span>
          {!isCollapsed && (
            <span className="min-w-0">
              <span className="block text-[15px] font-bold tracking-tight text-foreground">Bntec</span>
              <span className="mt-0.5 block text-[10px] font-medium tracking-[0.12em] text-muted-foreground">BUSINESS HUB</span>
            </span>
          )}
        </Link>

        <div className="flex items-center gap-1">
          <Button
            type="button"
            variant="ghost"
            size="icon"
            onClick={onMobileClose}
            aria-label="Close navigation"
            className="h-8 w-8 rounded-lg text-muted-foreground lg:hidden"
          >
            <X className="h-4 w-4" />
          </Button>
          <Button
            type="button"
            variant="ghost"
            size="icon"
            onClick={() => setIsCollapsed((collapsed) => !collapsed)}
            aria-label={isCollapsed ? "Expand sidebar" : "Collapse sidebar"}
            className="hidden h-8 w-8 rounded-lg text-muted-foreground hover:bg-secondary hover:text-foreground lg:inline-flex"
          >
            <ChevronLeft className={cn("h-4 w-4 transition-transform", isCollapsed && "rotate-180")} />
          </Button>
        </div>
      </div>

      <nav aria-label="Main navigation" className="min-h-0 flex-1 space-y-1 overflow-y-auto overflow-x-hidden px-3 py-5">
        {!isCollapsed && (
          <p className="px-3 pb-2 text-[10px] font-semibold uppercase tracking-[0.16em] text-muted-foreground/65">
            Workspace
          </p>
        )}

        {navItems.map((item, index) => (
          <SidebarNavItem
            key={item.href || item.label || index}
            item={item}
            pathname={pathname}
            isCollapsed={isCollapsed}
            onExpand={() => setIsCollapsed(false)}
            onNavigate={onMobileClose}
          />
        ))}

        {isSuperAdmin && (
          <div className="mt-5 border-t border-border/70 pt-4">
            {!isCollapsed && (
              <p className="px-3 pb-2 text-[10px] font-semibold uppercase tracking-[0.16em] text-muted-foreground/65">
                Platform
              </p>
            )}
            <Link
              href="/dashboard/admin"
              onClick={onMobileClose}
              aria-current={pathname.startsWith("/dashboard/admin") ? "page" : undefined}
              title={isCollapsed ? t("admin") : undefined}
              className={cn(
                "flex min-h-10 items-center gap-3 rounded-xl px-3 py-2.5 text-sm transition-colors",
                pathname.startsWith("/dashboard/admin")
                  ? "bg-primary/10 font-semibold text-primary"
                  : "text-muted-foreground hover:bg-secondary hover:text-foreground",
                isCollapsed && "justify-center px-2"
              )}
            >
              <ShieldCheck className="h-[18px] w-[18px] shrink-0" />
              {!isCollapsed && <span>{t("admin")}</span>}
            </Link>
          </div>
        )}
      </nav>

      <div className="shrink-0 border-t border-border/70 bg-muted/20 p-3">
        {!isCollapsed && (
          <div className="mb-3 flex items-center justify-between rounded-lg px-2 py-1">
            <span className="text-xs font-medium text-muted-foreground">Language</span>
            <LanguageSwitcher />
          </div>
        )}

        <button
          type="button"
          onClick={() => void signOutAction()}
          title={isCollapsed ? t("signOut") : undefined}
          className={cn(
            "group/logout flex min-h-10 w-full items-center gap-3 rounded-xl px-3 py-2.5 text-sm font-medium text-muted-foreground transition-colors hover:bg-destructive/10 hover:text-destructive",
            isCollapsed && "justify-center px-2"
          )}
        >
          <LogOut className="h-[18px] w-[18px] shrink-0 transition-transform group-hover/logout:-translate-x-0.5" />
          {!isCollapsed && <span>{t("signOut")}</span>}
        </button>
      </div>
    </aside>
  );
}
