"use client";

import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { Suspense, useState } from "react";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Field, Input } from "@/components/ui/form";
import { Alert } from "@/components/ui/alert";
import { apiFetch, ApiError } from "@/lib/client/api";

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const SENT = "Si un compte existe pour cette adresse, vous allez recevoir un e-mail avec un lien valable 30 minutes. Pensez à regarder dans les indésirables.";

export default function ForgotPage() {
  return (
    <Suspense>
      <Forgot />
    </Suspense>
  );
}

function Forgot() {
  const expired = useSearchParams().get("expire") === "1";
  const [fieldError, setFieldError] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [sent, setSent] = useState(false);
  const [demoLink, setDemoLink] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  async function onSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const email = String(new FormData(e.currentTarget).get("email") ?? "").trim();
    const found = !email ? "Saisissez votre adresse e-mail." : !EMAIL_RE.test(email) ? "Cette adresse e-mail semble incomplète (exemple : prenom@exemple.ch)." : null;
    setFieldError(found);
    setError(null);
    if (found) {
      e.currentTarget.querySelector<HTMLInputElement>("#email")?.focus();
      return;
    }
    setLoading(true);
    try {
      const out = await apiFetch<{ ok: true; demoLink?: string }>("/api/auth/password/forgot", { method: "POST", json: { email } });
      setDemoLink(out.demoLink ?? null);
      setSent(true);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Envoi impossible. Vérifiez votre connexion internet, puis réessayez.");
    } finally {
      setLoading(false);
    }
  }

  return (
    <Card>
      <CardContent className="pt-5 sm:pt-6">
        <h1 className="mb-1 text-2xl leading-tight font-bold tracking-tight">Mot de passe oublié</h1>
        <p className="mb-4 text-sm text-muted">Indiquez votre e-mail : nous vous envoyons un lien pour choisir un nouveau mot de passe.</p>
        {expired && !sent && (
          <Alert tone="warning" className="mb-3">
            Ce lien n&apos;est plus valable. Demandez-en un nouveau ci-dessous.
          </Alert>
        )}
        {sent ? (
          <div className="space-y-3">
            <Alert tone="success" live>
              {SENT}
            </Alert>
            {demoLink && (
              <div className="text-sm">
                <p className="text-muted">Démo locale : lien affiché faute d&apos;e-mail</p>
                <a href={demoLink} className="inline-flex min-h-11 items-center font-medium break-all text-accent hover:underline">
                  Choisir un nouveau mot de passe
                </a>
              </div>
            )}
          </div>
        ) : (
          <form onSubmit={onSubmit} noValidate className="space-y-3">
            <Field label="E-mail" htmlFor="email" error={fieldError}>
              <Input id="email" name="email" type="email" inputMode="email" autoComplete="email" autoCapitalize="none" autoCorrect="off" spellCheck={false} enterKeyHint="send" autoFocus required />
            </Field>
            {error && (
              <Alert tone="danger" live>
                {error}
              </Alert>
            )}
            <Button type="submit" className="w-full" size="lg" loading={loading}>
              Recevoir le lien
            </Button>
          </form>
        )}
        <p className="mt-4 text-center text-sm">
          <Link href="/connexion" className="inline-flex min-h-11 items-center font-medium text-accent hover:underline">
            Retour à la connexion
          </Link>
        </p>
      </CardContent>
    </Card>
  );
}
