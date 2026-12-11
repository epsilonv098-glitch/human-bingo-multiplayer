import test from "node:test";
import assert from "node:assert/strict";
import { makeParticipants, PROMPTS, submit, isUnlocked } from "../scripts/simulate-lib.mjs";

test("70 participants receive the same eight prompts with a center free square", () => {
  const ps = makeParticipants(70);
  assert.equal(new Set(ps.map(p => p.id)).size, 70);
  assert.equal(new Set(ps.map(p => p.code)).size, 70);
  for (const p of ps) {
    assert.equal(p.layout.length, 9);
    assert.equal(p.layout[4], "FREE");
    assert.deepEqual(new Set(p.layout.filter(x => x !== "FREE")), new Set(PROMPTS.map(x => x.id)));
  }
});

test("additional prompts remain locked until four mandatory prompts complete", () => {
  const participants = makeParticipants(5);
  const [p, ...others] = participants;
  const game = { status: "running" };
  assert.throws(() => submit(p, others[0].code, "a1", participants, game), /Locked/);
  for (const [index, q] of PROMPTS.filter(x => x.category === "mandatory").entries()) {
    submit(p, others[index].code, q.id, participants, game);
  }
  assert.equal(isUnlocked(p), true);
});

test("same nominee can be selected by different players but not twice on one card", () => {
  const ps = makeParticipants(3);
  const game = { status: "running" };
  submit(ps[0], ps[1].code, "m1", ps, game);
  submit(ps[1], ps[0].code, "m1", ps, game);
  assert.throws(() => submit(ps[0], ps[2].code, "m2", ps, game), /already been used/);
});

test("blackout is the only win and multiple winners do not stop the event", () => {
  const ps = makeParticipants(9);
  const game = { status: "running" };
  for (const p of ps) {
    const targets = ps.filter(candidate => candidate.code !== p.code).slice(0, 8);
    for (const [index, q] of PROMPTS.entries()) {
      submit(p, targets[index].code, q.id, ps, game);
      if (index === 3) assert.equal(p.winnerAt, null);
    }
    assert.ok(p.winnerAt);
  }
  assert.equal(game.status, "running");
});

test("event can only stop submissions when host ends it", () => {
  const ps = makeParticipants(2);
  const game = { status: "ended" };
  assert.throws(() => submit(ps[0], ps[1].code, "m1", ps, game), /not accepting/);
});
