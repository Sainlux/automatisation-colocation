import { describe, expect, it } from "vitest";
import { addGroupMember, createGroup, listGroupMembers, removeGroupMember, updateGroupMember } from "@/lib/agents/group-agent";
import { FakeMailer, joinOrg, makeUser, memoryStore } from "./helpers";

async function setup() {
  const store = memoryStore();
  const mailer = new FakeMailer();
  const leader = await makeUser(store, "Responsable", mailer);
  const other = await joinOrg(leader, await makeUser(store, "Membre", mailer));
  const g = await createGroup(leader, { name: "Cellule Nord", color: "#1d4ed8" });
  await addGroupMember(leader, g.id, other.userId);
  const { members } = await listGroupMembers(leader, g.id);
  const mine = members.find((m) => m.userId === leader.userId)!;
  const theirs = members.find((m) => m.userId === other.userId)!;
  return { leader, g, mine, theirs };
}

describe("lot D — un groupe garde toujours un responsable", () => {
  it("refuse de rétrograder le dernier responsable", async () => {
    const { leader, g, mine } = await setup();
    await expect(updateGroupMember(leader, g.id, mine.id, "member")).rejects.toMatchObject({ status: 400 });
  });

  it("refuse que le dernier responsable quitte le groupe", async () => {
    const { leader, g, mine } = await setup();
    await expect(removeGroupMember(leader, g.id, mine.id)).rejects.toMatchObject({ status: 400 });
  });

  it("autorise une fois un autre responsable nommé", async () => {
    const { leader, g, mine, theirs } = await setup();
    await updateGroupMember(leader, g.id, theirs.id, "leader");
    await updateGroupMember(leader, g.id, mine.id, "member");
    await removeGroupMember(leader, g.id, mine.id);
  });

  it("autorise de retirer un simple membre", async () => {
    const { leader, g, theirs } = await setup();
    await removeGroupMember(leader, g.id, theirs.id);
  });
});
