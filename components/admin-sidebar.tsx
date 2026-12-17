"use client";

import { useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import {
  Building2,
  Package,
  CreditCard,
  Activity,
  ArrowLeft,
  ShieldCheck,
  LogOut,
  Users,
  Globe,
  ChevronLeft,
  Key,
  MonitorSmartphone,
  Terminal,
  Database,
  X,
} from "lucide-react";
import { Button } from "@/components/ui/button";
import { toast } from "sonner";
import { cn } from "@/lib/utils";

interface AdminSidebarProps {
  signOutAction: () => Promise<void>;
  mobileOpen: boolean;
  onMobileClose: () => void;
}

export function AdminSidebar({
  signOutAction,
  mobileOpen,
  onMobileClose,
}: AdminSidebarProps) {
  const [isCollapsed, setIsCollapsed] = useState(false);
  const pathname = (usePathname() ?? "").replace(/^\/(ar|en|fr)(?=\/)/, "");

  const navItems = [
    { href: "/dashboard/admin", icon: Activity, label: "System overview" },
    { href: "/dashboard/admin/operations", icon: Terminal, label: "System operations" },
    { href: "/dashboard/admin/companies", icon: Building2, label: "Workspaces" },
    { href: "/dashboard/admin/users", icon: Users, label: "User directory" },
    { href: "/dashboard/admin/customers", icon: ShieldCheck, label: "Customers" },
    { href: "/dashboard/admin/inventory", icon: Package, label: "Global inventory" },
    { href: "/dashboard/admin/licenses", icon: Key, label: "POS licensing" },
    { href: "/dashboard/admin/telemetry", icon: MonitorSmartphone, label: "POS telemetry" },
    { href: "/dashboard/admin/plans", icon: CreditCard, label: "Plans & billing" },
    { href: "/dashboard/admin/settings", icon: Globe, label: "Platform settings" },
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
        <Link href="/dashboard/admin" onClick={onMobileClose} className="flex min-w-0 items-center gap-3">
          <span className="flex h-10 w-10 shrink-0 items-center justify-center overflow-hidden rounded-xl bg-primary/10 ring-1 ring-primary/15">
            <img src="/Icon.png" alt="Bntec" className="h-full w-full object-cover" />
          </span>
          {!isCollapsed && (
            <span className="min-w-0">
              <span className="block text-[15px] font-bold tracking-tight text-foreground">Bntec</span>
              <span className="mt-0.5 block text-[10px] font-medium tracking-[0.12em] text-muted-foreground">PLATFORM ADMIN</span>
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

      <nav aria-label="Platform administration" className="min-h-0 flex-1 space-y-1 overflow-y-auto overflow-x-hidden px-3 py-5">
        {!isCollapsed && (
          <p className="px-3 pb-2 text-[10px] font-semibold uppercase tracking-[0.16em] text-muted-foreground/65">
            Platform
          </p>
        )}

        {navItems.map((item) => {
          const isActive =
            pathname === item.href ||
            (item.href !== "/dashboard/admin" && pathname.startsWith(`${item.href}/`));

          return (
            <Link
              key={item.href}
              href={item.href}
              onClick={onMobileClose}
              aria-current={isActive ? "page" : undefined}
              title={isCollapsed ? item.label : undefined}
              className={cn(
                "group/nav flex min-h-10 items-center gap-3 rounded-xl px-3 py-2.5 text-sm transition-colors",
                isActive
                  ? "bg-primary/10 font-semibold text-primary"
                  : "text-muted-foreground hover:bg-secondary hover:text-foreground",
                isCollapsed && "justify-center px-2"
              )}
            >
              <item.icon className="h-[18px] w-[18px] shrink-0" />
              {!isCollapsed && <span className="truncate">{item.label}</span>}
              {isActive && !isCollapsed && <span className="ms-auto h-1.5 w-1.5 rounded-full bg-primary" />}
            </Link>
          );
        })}

        {!isCollapsed && (
          <div className="px-1 pt-5">
            <Button
              type="button"
              variant="outline"
              size="sm"
              onClick={async () => {
                const res = await fetch("/api/debug/seed", { method: "POST" });
                if (res.ok) toast.success("Archives successfully synchronized.");
                else toast.error("Synchronization failed.");
              }}
              className="h-auto w-full justify-start gap-2 rounded-xl border-border/80 bg-muted/30 px-3 py-3 text-start text-xs font-medium text-muted-foreground hover:bg-secondary hover:text-foreground"
            >
              <Database className="h-4 w-4 shrink-0 text-primary" />
              <span className="min-w-0">
                <span className="block font-semibold text-foreground">Seed engine</span>
                <span className="mt-0.5 block text-[11px] font-normal text-muted-foreground">Inject synthetic dataset</span>
              </span>
            </Button>
          </div>
        )}

        <div className="mt-5 border-t border-border/70 pt-4">
          {!isCollapsed && (
            <p className="px-3 pb-2 text-[10px] font-semibold uppercase tracking-[0.16em] text-muted-foreground/65">
              Workspace
            </p>
          )}
          <Link
            href="/dashboard"
            onClick={onMobileClose}
            title={isCollapsed ? "Return to workspace" : undefined}
            className={cn(
              "flex min-h-10 items-center gap-3 rounded-xl px-3 py-2.5 text-sm text-muted-foreground transition-colors hover:bg-secondary hover:text-foreground",
              isCollapsed && "justify-center px-2"
            )}
          >
            <ArrowLeft className="h-[18px] w-[18px] shrink-0 rtl:rotate-180" />
            {!isCollapsed && <span>Return to workspace</span>}
          </Link>
        </div>
      </nav>

      <div className="shrink-0 border-t border-border/70 bg-muted/20 p-3">
        {!isCollapsed && (
          <div className="mb-2 flex items-center gap-3 rounded-lg px-2 py-2">
            <span className="flex h-8 w-8 items-center justify-center rounded-lg bg-primary/10 text-[11px] font-bold text-primary">AD</span>
            <span className="min-w-0">
              <span className="block text-xs font-semibold text-foreground">Superuser</span>
              <span className="mt-0.5 block text-[10px] font-medium text-emerald-600 dark:text-emerald-400">Administrator</span>
            </span>
          </div>
        )}

        <form action={signOutAction} className="w-full">
          <button
            type="submit"
            title={isCollapsed ? "Sign out" : undefined}
            className={cn(
              "flex min-h-10 w-full items-center gap-3 rounded-xl px-3 py-2.5 text-sm font-medium text-muted-foreground transition-colors hover:bg-destructive/10 hover:text-destructive",
              isCollapsed && "justify-center px-2"
            )}
          >
            <LogOut className="h-[18px] w-[18px] shrink-0" />
            {!isCollapsed && <span>Sign out</span>}
          </button>
        </form>
      </div>
    </aside>
  );
}
