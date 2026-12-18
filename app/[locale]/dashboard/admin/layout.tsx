import { getUserContext } from "@/lib/auth/authorization";
import { redirect } from "next/navigation";

export default async function AdminLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  const context = await getUserContext();

  if (!context) {
    redirect("/auth/login?error=access_revoked");
  }

  if (!context.isSuperAdmin) {
    redirect("/dashboard");
  }

  return (
    <div className="relative flex-1 animate-in fade-in slide-in-from-bottom-4 duration-1000">
      <div className="absolute top-0 right-0 w-[500px] h-[500px] bg-indigo-500/5 blur-[120px] rounded-full pointer-events-none" />
      {children}
    </div>
  );
}
