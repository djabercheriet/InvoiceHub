"use client";

import { Button } from "@/components/ui/button";
import { ShieldAlert } from "lucide-react";

interface PayPalButtonProps {
  invoiceId: string;
  amount: number;
  currency: string;
  onSuccess: (details: any) => void;
}

export function PayPalButton(_props: PayPalButtonProps) {
  return (
    <div className="w-full space-y-2">
      <Button
        type="button"
        disabled
        className="w-full bg-muted text-muted-foreground font-semibold h-12 shadow-none cursor-not-allowed"
      >
        <ShieldAlert className="mr-2 h-4 w-4" />
        Online payment unavailable
      </Button>
      <p className="text-center text-xs text-muted-foreground">
        Secure online payment is not configured yet. Please contact the invoice issuer for payment instructions.
      </p>
    </div>
  );
}
