import { randomUUID } from "node:crypto";
import { afterEach, describe, expect, it, vi } from "vitest";
import { eq } from "drizzle-orm";

vi.mock("~/server/auth", () => ({ auth: vi.fn() }));

import { db } from "~/server/db";
import { users } from "~/server/db/schema";
import { packingListsRouter } from "~/server/api/routers/packing-lists";

const createdUserEmails: string[] = [];

async function createTestUser() {
  const email = `packing-list-test-${randomUUID()}@example.test`;
  const [user] = await db.insert(users).values({ email }).returning({ id: users.id });

  if (!user) {
    throw new Error("Failed to create integration test user.");
  }

  createdUserEmails.push(email);
  return user.id;
}

function createCaller(userId: number) {
  return packingListsRouter.createCaller({
    db,
    headers: new Headers(),
    session: {
      expires: new Date(Date.now() + 60_000).toISOString(),
      user: { id: String(userId), role: "user" },
    },
  });
}

afterEach(async () => {
  for (const email of createdUserEmails.splice(0)) {
    await db.delete(users).where(eq(users.email, email));
  }
});

describe("packingListsRouter with PostgreSQL", () => {
  it("creates, lists, reads, updates, and deletes a user's packing list", async () => {
    const userId = await createTestUser();
    const caller = createCaller(userId);

    const created = await caller.create({ title: "Alpine weekend", type: "hiking" });
    if (!created) {
      throw new Error("Packing list was not returned from create.");
    }

    expect(created).toMatchObject({
      userId,
      title: "Alpine weekend",
      type: "hiking",
    });
    expect(await caller.getById({ id: created.id })).toMatchObject({
      id: created.id,
      userId,
      title: "Alpine weekend",
    });
    expect(await caller.getAll()).toEqual([expect.objectContaining({ id: created.id })]);

    const updated = await caller.update({ id: created.id, title: "Alpine weekend revised" });
    expect(updated).toMatchObject({ id: created.id, title: "Alpine weekend revised" });

    await caller.delete({ id: created.id });
    expect(await caller.getById({ id: created.id })).toBeNull();
  });

  it("does not expose or modify a list owned by another user", async () => {
    const ownerId = await createTestUser();
    const otherUserId = await createTestUser();
    const owner = createCaller(ownerId);
    const otherUser = createCaller(otherUserId);
    const created = await owner.create({ title: "Owner list", type: "camping" });
    if (!created) {
      throw new Error("Packing list was not returned from create.");
    }

    expect(await otherUser.getById({ id: created.id })).toBeNull();
    expect(await otherUser.update({ id: created.id, title: "Changed by other user" })).toBeUndefined();

    await otherUser.delete({ id: created.id });
    expect(await owner.getById({ id: created.id })).toMatchObject({
      id: created.id,
      userId: ownerId,
      title: "Owner list",
    });
  });
});
