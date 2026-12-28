"use client";

import Link from "next/link";
import { useState } from "react";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Field } from "@/components/ui/form";
import { Alert } from "@/components/ui/alert";
import { PasswordInput } from "@/components/app/password-input";
import { apiFetch, ApiError } from "@/lib/client/api";

const MIN = 10;

export default function NewPasswordPage() {
  const [fieldError, setFieldError] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [expired, setExpired] = useState(false);
  const [loading, setLoading] = useState(false);

  async function onSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const password = String(new FormData(e.currentTarget).get("password") ?? "");
    const found = password.length < MIN ? `Choisissez un mot de passe d'au moins ${MIN} caractères.` : null;
    setFieldError(found);
    setError(null);
    if (found) {
      e.currentTarget.querySelector<HTMLInputElement>("#password")?.focus();
      return;
    }
    // Mode local : jeton dans le fragment (#jeton=…). Mode Supabase : session de récupération déjà ouverte.
    const token = new URLSearchParams(window.location.hash.slice(1)).get("jeton") ?? undefined;
    setLoading(true);
    try {
      await apiFetch("/api/auth/password", { method: "POST", json: { token, password }, noAuthRedirect: true });
      window.location.href = "/";
    } catch (err) {
      setExpired(err instanceof ApiError && err.code === "reset_expired");
      setError(err instanceof ApiError ? err.message : "Enregistrement impossible. Vérifiez votre connexion internet, puis réessayez.");
      setLoading(false);
    }
  }

  return (
    <Card>
      <CardContent className="pt-5 sm:pt-6">
        <h1 className="mb-1 text-2xl leading-tight font-bold tracking-tight">Nouveau mot de passe</h1>
        <p className="mb-4 text-sm text-muted">Choisissez un mot de passe d&apos;au moins {MIN} caractères. Vos autres appareils seront déconnectés.</p>
        <form onSubmit={onSubmit} noValidate className="space-y-3">
          <Field label="Nouveau mot de passe" htmlFor="password" error={fieldError}>
            <PasswordInput id="password" name="password" autoComplete="new-password" minLength={MIN} showCount enterKeyHint="done" autoFocus required />
          </Field>
          {error && (
            <Alert tone="danger" live>
              {error}
              {expired && (
                <>
                  {" "}
                  <Link href="/mot-de-passe-oublie" className="font-medium text-accent underline">
                    Demander un nouveau lien
                  </Link>
                </>
              )}
            </Alert>
          )}
          <Button type="submit" className="w-full" size="lg" loading={loading}>
            Enregistrer le mot de passe
          </Button>
        </form>
      </CardContent>
    </Card>
  );
}
