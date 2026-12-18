import { NextResponse } from "next/server";

export async function POST() {
  return NextResponse.json(
    {
      success: false,
      code: "PAYMENT_PROVIDER_NOT_CONFIGURED",
      error: "Online payments are unavailable until a verified payment provider is configured.",
    },
    {
      status: 503,
      headers: { "Cache-Control": "no-store" },
    },
  );
}
