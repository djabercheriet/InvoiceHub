"use client";

import {
  Search,
  Bell,
  User,
  Command as CommandIcon,
  LogOut,
  Menu,
} from "lucide-react";
import { ThemeToggle } from "@/components/theme-toggle";
import { Button } from "@/components/ui/button";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { Avatar, AvatarFallback } from "@/components/ui/avatar";

interface DashboardHeaderProps {
  signOutAction: () => Promise<void>;
  userEmail?: string;
  onMenuClick: () => void;
}

export function DashboardHeader({
  signOutAction,
  userEmail,
  onMenuClick,
}: DashboardHeaderProps) {
  const handleSearchClick = () => {
    const event = new KeyboardEvent("keydown", {
      key: "k",
      metaKey: true,
      ctrlKey: true,
      bubbles: true,
    });
    document.dispatchEvent(event);
  };

  const initials = userEmail?.split("@")[0]?.slice(0, 2).toUpperCase() ?? "U";

  return (
    <header className="dashboard-topbar sticky top-0 z-30 flex h-[68px] w-full shrink-0 items-center justify-between gap-3 border-b border-border/70 bg-background/90 px-4 backdrop-blur-xl sm:px-6 lg:px-7 2xl:px-10">
      <div className="flex min-w-0 flex-1 items-center gap-3">
        <Button
          type="button"
          variant="ghost"
          size="icon"
          onClick={onMenuClick}
          aria-label="Open navigation"
          className="h-9 w-9 shrink-0 rounded-xl text-muted-foreground hover:bg-secondary hover:text-foreground lg:hidden"
        >
          <Menu className="h-[18px] w-[18px]" />
        </Button>

        <button
          type="button"
          onClick={handleSearchClick}
          aria-label="Open quick search"
          className="group flex h-10 min-w-0 w-full max-w-[440px] items-center gap-3 rounded-xl border border-border/80 bg-card px-3.5 text-muted-foreground transition-colors hover:border-primary/35 hover:bg-secondary/60 sm:px-4"
        >
          <Search className="h-4 w-4 shrink-0 transition-colors group-hover:text-primary" />
          <span className="min-w-0 flex-1 truncate text-start text-[13px] font-medium">
            <span className="hidden sm:inline">Search invoices, customers, products...</span>
            <span className="sm:hidden">Search...</span>
          </span>
          <span className="hidden shrink-0 items-center gap-1 rounded-md border border-border/70 bg-muted/60 px-1.5 py-1 text-[10px] font-semibold text-muted-foreground sm:inline-flex">
            <CommandIcon className="h-3 w-3" /> K
          </span>
        </button>
      </div>

      <div className="flex shrink-0 items-center gap-1.5 sm:gap-2">
        <ThemeToggle />

        <Button
          type="button"
          variant="ghost"
          size="icon"
          aria-label="Notifications"
          className="relative h-9 w-9 rounded-xl text-muted-foreground hover:bg-secondary hover:text-foreground"
        >
          <Bell className="h-[18px] w-[18px]" />
          <span className="absolute end-2 top-2 h-1.5 w-1.5 rounded-full bg-primary ring-2 ring-background" />
        </Button>

        <span className="mx-1 hidden h-6 w-px bg-border sm:block" />

        <DropdownMenu>
          <DropdownMenuTrigger asChild>
            <Button
              type="button"
              variant="ghost"
              aria-label="Open account menu"
              className="h-10 w-10 rounded-xl p-0 transition-colors hover:bg-secondary"
            >
              <Avatar className="h-8 w-8 rounded-lg">
                <AvatarFallback className="rounded-lg bg-primary/10 text-[11px] font-bold text-primary">
                  {initials}
                </AvatarFallback>
              </Avatar>
            </Button>
          </DropdownMenuTrigger>

          <DropdownMenuContent className="mt-2 w-60 rounded-xl border-border bg-card shadow-xl" align="end" forceMount>
            <DropdownMenuLabel className="font-normal">
              <div className="flex min-w-0 flex-col gap-1">
                <span className="text-sm font-semibold text-foreground">Account profile</span>
                <span className="truncate text-xs text-muted-foreground">{userEmail}</span>
              </div>
            </DropdownMenuLabel>
            <DropdownMenuSeparator />
            <DropdownMenuItem className="m-1 cursor-pointer rounded-lg py-2 font-medium">
              <User className="me-2 h-4 w-4 text-muted-foreground" />
              <span>Personal profile</span>
            </DropdownMenuItem>
            <DropdownMenuItem
              onClick={() => void signOutAction()}
              className="m-1 cursor-pointer rounded-lg py-2 font-medium text-destructive focus:text-destructive"
            >
              <LogOut className="me-2 h-4 w-4" />
              <span>Sign out</span>
            </DropdownMenuItem>
          </DropdownMenuContent>
        </DropdownMenu>
      </div>
    </header>
  );
}
