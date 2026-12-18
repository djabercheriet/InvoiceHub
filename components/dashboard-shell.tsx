"use client";

import { useState } from "react";
import { usePathname } from "next/navigation";
import { ReactNode } from "react";
import { DashboardSidebar } from "./dashboard-sidebar";
import { AdminSidebar } from "./admin-sidebar";
import { DashboardHeader } from "./dashboard-header";

interface DashboardShellProps {
  children: ReactNode;
  isSuperAdmin: boolean;
  userEmail: string | undefined;
  signOutAction: () => Promise<void>;
}

export function DashboardShell({
  children,
  isSuperAdmin,
  userEmail,
  signOutAction,
}: DashboardShellProps) {
  const pathname = usePathname();
  const normalizedPathname = pathname?.replace(/^\/(ar|en|fr)(?=\/)/, "") ?? "";
  const isAdminPath = normalizedPathname.startsWith("/dashboard/admin");
  const [mobileNavigationOpen, setMobileNavigationOpen] = useState(false);

  const closeMobileNavigation = () => setMobileNavigationOpen(false);

  return (
    <div className="dashboard-app flex h-dvh min-h-dvh w-full overflow-hidden bg-background text-foreground">
      {mobileNavigationOpen && (
        <button
          type="button"
          aria-label="Close navigation"
          onClick={closeMobileNavigation}
          className="fixed inset-0 z-40 bg-slate-950/45 backdrop-blur-[2px] lg:hidden"
        />
      )}

      {isAdminPath ? (
        <AdminSidebar
          signOutAction={signOutAction}
          mobileOpen={mobileNavigationOpen}
          onMobileClose={closeMobileNavigation}
        />
      ) : (
        <DashboardSidebar
          isSuperAdmin={isSuperAdmin}
          signOutAction={signOutAction}
          mobileOpen={mobileNavigationOpen}
          onMobileClose={closeMobileNavigation}
        />
      )}

      <div className="flex min-h-0 min-w-0 flex-1 flex-col">
        <DashboardHeader
          signOutAction={signOutAction}
          userEmail={userEmail}
          onMenuClick={() => setMobileNavigationOpen(true)}
        />

        <main className="dashboard-main min-h-0 flex-1 overflow-y-auto page-fade-in">
          <div className="dashboard-content mx-auto w-full max-w-[1520px] px-4 py-6 sm:px-6 lg:px-7 lg:py-8 2xl:px-10">
            {children}
          </div>
        </main>
      </div>
    </div>
  );
}
