import { api } from "@/lib/http/api";
import { listInvitations } from "@/lib/agents/invitation-agent";

export const GET = api(async ({ ctx }) => listInvitations(ctx));
