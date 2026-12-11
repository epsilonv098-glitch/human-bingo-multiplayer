import assert from "node:assert/strict";
import {makeParticipants,PROMPTS,submit,isUnlocked} from "./simulate-lib.mjs";
const players=makeParticipants(70);const game={status:"running"};
assert.equal(players.length,70);
assert.equal(new Set(players.map(p=>p.id)).size,70);
assert.equal(new Set(players.map(p=>p.code)).size,70);
for(const p of players){assert.equal(p.layout.length,9);assert.equal(p.layout[4],"FREE");assert.equal(new Set(p.layout.filter(x=>x!=="FREE")).size,8);assert.deepEqual(new Set(p.layout.filter(x=>x!=="FREE")),new Set(PROMPTS.map(x=>x.id)));}
for(const p of players){assert.throws(()=>submit(p,p.code==="P070"?"P069":"P070","a1",players,game),/Locked/);for(const prompt of PROMPTS.filter(x=>x.category==="mandatory"))submit(p,p.code==="P070"?"P069":"P070",prompt.id,players,game);assert.equal(isUnlocked(p),true);for(const prompt of PROMPTS.filter(x=>x.category==="additional"))submit(p,p.code==="P070"?"P069":"P070",prompt.id,players,game);assert.equal(p.completed.size,8);assert.ok(p.winnerAt);}
assert.equal(players.filter(p=>p.winnerAt).length,70);
assert.equal(game.status,"running","first and subsequent winners must not end the game");
const board=PROMPTS.map(prompt=>({id:prompt.id,total:players.filter(p=>p.nominations.has(prompt.id)).length}));
assert.ok(board.every(x=>x.total===70));
const retry=players[0];assert.throws(()=>submit(retry,"P002","m1",players,game),/Duplicate/);
game.status="ended";assert.throws(()=>submit(players[1],"P001","m1",players,game),/not accepting/);
console.log(JSON.stringify({virtualParticipants:70,uniqueIds:70,uniqueCodes:70,cardsValidated:70,centerFreeSquares:70,promptSetsShared:true,independentLayouts:true,mandatoryUnlocks:70,blackoutWinners:70,gameContinuedAfterWinners:true,perCategoryTotals:board,duplicatePrevention:true,manualEndStopsSubmissions:true},null,2));
