import "@/styles/dashboard-refinement.css";
import { getUserContext } from "@/lib/auth/authorization";
import { createClient } from "@/lib/supabase/server";
import { redirect } from "next/navigation";
import { DashboardSidebar } from "@/components/dashboard-sidebar";
import { DashboardHeader } from "@/components/dashboard-header";
import { CommandPalette } from "@/components/ui/command-palette";
import { DashboardShell } from "@/components/dashboard-shell";

async function handleSignOut() {
  "use server";
  const supabase = await createClient();
  await supabase.auth.signOut();
  redirect("/auth/login");
}

export default async function DashboardLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  const context = await getUserContext();

  if (!context) {
    redirect("/auth/login?error=access_revoked");
  }

  const isSuperAdmin = context.isSuperAdmin;

  return (
    <>
      <CommandPalette />
      <DashboardShell
        isSuperAdmin={isSuperAdmin}
        userEmail={context.email}
        signOutAction={handleSignOut}
      >
        {children}
      </DashboardShell>
    </>
  );
}
