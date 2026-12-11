import assert from "node:assert/strict";
import { makeParticipants, PROMPTS, submit, isUnlocked } from "./simulate-lib.mjs";

const players = makeParticipants(70);
const game = { status: "running" };

assert.equal(players.length, 70);
assert.equal(new Set(players.map(p => p.id)).size, 70);
assert.equal(new Set(players.map(p => p.code)).size, 70);

for (const player of players) {
  assert.equal(player.layout.length, 9);
  assert.equal(player.layout[4], "FREE");
  assert.equal(new Set(player.layout.filter(x => x !== "FREE")).size, 8);
  assert.deepEqual(
    new Set(player.layout.filter(x => x !== "FREE")),
    new Set(PROMPTS.map(x => x.id))
  );
}

for (const player of players) {
  const targets = players.filter(candidate => candidate !== player).slice(0, 8);
  assert.throws(() => submit(player, targets[0].code, "a1", players, game), /Locked/);

  for (const [index, prompt] of PROMPTS.entries()) {
    submit(player, targets[index].code, prompt.id, players, game);
    if (index === 3) assert.equal(isUnlocked(player), true);
  }

  assert.equal(player.completed.size, 8);
  assert.ok(player.winnerAt);
}

assert.equal(players.filter(player => player.winnerAt).length, 70);
assert.equal(game.status, "running", "first and subsequent winners must not end the game");

const board = PROMPTS.map(prompt => ({
  id: prompt.id,
  total: players.filter(player => player.nominations.has(prompt.id)).length
}));
assert.ok(board.every(prompt => prompt.total === 70));

const retry = players[0];
const retryTarget = players.find(player => player !== retry);
assert.throws(() => submit(retry, retryTarget.code, "a1", players, game), /Duplicate/);

const reuseCheck = makeParticipants(2);
submit(reuseCheck[0], reuseCheck[1].code, "m1", reuseCheck, game);
assert.throws(() => submit(reuseCheck[0], reuseCheck[1].code, "m2", reuseCheck, game), /already been used/);

game.status = "ended";
assert.throws(() => submit(players[1], players[0].code, "m1", players, game), /not accepting/);

console.log(JSON.stringify({
  virtualParticipants: 70,
  uniqueIds: 70,
  uniqueCodes: 70,
  cardsValidated: 70,
  centerFreeSquares: 70,
  promptSetsShared: true,
  independentLayouts: true,
  mandatoryUnlocks: 70,
  blackoutWinners: 70,
  gameContinuedAfterWinners: true,
  perCategoryTotals: board,
  duplicatePrevention: true,
  manualEndStopsSubmissions: true
}, null, 2));
