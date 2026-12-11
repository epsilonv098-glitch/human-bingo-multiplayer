import { randomInt, randomUUID } from "node:crypto";
export const PROMPTS = [
 {id:"m1",category:"mandatory"},{id:"m2",category:"mandatory"},
 {id:"m3",category:"mandatory"},{id:"m4",category:"mandatory"},
 {id:"a1",category:"additional"},{id:"a2",category:"additional"},
 {id:"a3",category:"additional"},{id:"a4",category:"additional"}
];
export function shuffle(values){const a=[...values];for(let i=a.length-1;i>0;i--){const j=randomInt(i+1);[a[i],a[j]]=[a[j],a[i]];}return a;}
export function makeCard(){const ids=shuffle(PROMPTS.map(p=>p.id));return [...ids.slice(0,4),"FREE",...ids.slice(4)];}
export function makeParticipants(n=70){return Array.from({length:n},(_,i)=>({id:randomUUID(),code:`P${String(i+1).padStart(3,"0")}`,layout:makeCard(),completed:new Set(),nominations:new Map(),winnerAt:null}));}
export function isUnlocked(player){return PROMPTS.filter(p=>p.category==="mandatory").every(p=>player.completed.has(p.id));}
export function submit(player,target,promptId,participants,game){
 if(game.status!=="running")throw Error("Event is not accepting nominations");
 const prompt=PROMPTS.find(p=>p.id===promptId);if(!prompt)throw Error("Invalid prompt");
 if(prompt.category==="additional"&&!isUnlocked(player))throw Error("Locked prompt");
 if(player.completed.has(promptId))throw Error("Duplicate nomination");
 if(!participants.some(p=>p.code===target)||target===player.code)throw Error("Invalid nominated participant");
 if([...player.nominations.values()].includes(target))throw Error("This person has already been used on your card");
 player.completed.add(promptId);player.nominations.set(promptId,target);
 if(player.completed.size===8&&!player.winnerAt)player.winnerAt=new Date().toISOString();
 return {completed:player.completed.size,blackout:!!player.winnerAt};
}
