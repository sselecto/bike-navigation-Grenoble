// Build the compact Grenoble offline map directly from the daily BBBike OSM PBF.
// Requires Node.js and the bundled osm-pbf-parser under maps/tools.
import fs from 'node:fs';
import path from 'node:path';
import { createReadStream } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { pipeline } from 'node:stream/promises';

const here = path.dirname(fileURLToPath(import.meta.url));
const pbfPath = path.join(here, 'grenoble_region.osm.pbf');
const protoDir = path.join(here, 'tools', 'lib');
globalThis.__dirname = protoDir;
const parseOSM = (await import('./tools/osm-pbf-parser.mjs')).default;

const origin = { lat: 45.1885, lon: 5.7245 };
const cosLat = Math.cos(origin.lat * Math.PI / 180);
// 125 x 115 km local coverage, centered on Grenoble and inside France.
// Keep the source simplification at 2 m so the street/path detail is unchanged.
const limitX = 62500;
const limitY = 57500;
const classes = { motorway:0,motorway_link:0,trunk:0,trunk_link:0,primary:1,primary_link:1,
  secondary:2,secondary_link:2,tertiary:2,tertiary_link:2,residential:3,unclassified:3,
  living_street:3,cycleway:4,path:5,track:5,bridleway:5,pedestrian:5 };
const water = new Set(['river','canal']);
const nodes = new Map(), ways = new Map(), routes = [];
const inBounds = ll => Math.abs((ll.lon-origin.lon)*111320*cosLat)<=limitX && Math.abs((ll.lat-origin.lat)*111195)<=limitY;
const parser = parseOSM();
let seen={node:0,way:0,relation:0};
parser.on('data', items => {
  for (const e of items) {
    seen[e.type]++;
    if (e.type==='node') {
      if (Math.abs((e.lon-origin.lon)*111320*cosLat)<=limitX+3000 && Math.abs((e.lat-origin.lat)*111195)<=limitY+3000)
        nodes.set(e.id,[e.lon,e.lat]);
    } else if (e.type==='way') {
      const tags=e.tags||{}; const highway=tags.highway;
      if (!(highway in classes) && !water.has(tags.waterway)) continue;
      const coords=e.refs.map(id=>nodes.get(id)||null);
      if (coords.filter(Boolean).length<2 || !coords.some(c=>c&&inBounds({lon:c[0],lat:c[1]}))) continue;
      ways.set(e.id,{id:e.id,coords,cls:highway in classes?classes[highway]:6,route:false});
    } else if (e.type==='relation' && e.tags?.route==='bicycle') {
      const memberIds=(e.members||[]).filter(m=>m.type==='way').map(m=>m.id);
      routes.push({tags:e.tags,memberIds});
    }
  }
});
parser.on('error', e=>{console.error(e);process.exitCode=1;});
await pipeline(createReadStream(pbfPath),parser);

const routeIds=new Set();
for (const rel of routes) for (const id of rel.memberIds) if(ways.has(id)) routeIds.add(id);
for(const id of routeIds) ways.get(id).route=true;

function project([lon,lat]) {return [6371000*(lon-origin.lon)*Math.PI/180*cosLat,6371000*(lat-origin.lat)*Math.PI/180];}
function simplify(p,eps=2) {
  if(p.length<3)return p;
  const keep=new Uint8Array(p.length); keep[0]=keep[p.length-1]=1; const stack=[[0,p.length-1]];
  while(stack.length){const [a,b]=stack.pop();let best=eps,idx=-1;const [x1,y1]=p[a],[x2,y2]=p[b],dx=x2-x1,dy=y2-y1,l=dx*dx+dy*dy;
    for(let i=a+1;i<b;i++){const [x,y]=p[i];const t=l?Math.max(0,Math.min(1,((x-x1)*dx+(y-y1)*dy)/l)):0;const d=Math.hypot(x-(x1+t*dx),y-(y1+t*dy));if(d>best){best=d;idx=i;}}
    if(idx>=0){keep[idx]=1;stack.push([a,idx],[idx,b]);}}
  return p.filter((_,i)=>keep[i]);
}
function clipSegment(a,b){
  let t0=0,t1=1,dx=b[0]-a[0],dy=b[1]-a[1];
  for(const [p,q] of [[-dx,a[0]+limitX],[dx,limitX-a[0]],[-dy,a[1]+limitY],[dy,limitY-a[1]]]){
    if(p===0){if(q<0)return null;continue;}const t=q/p;if(p<0){if(t>t1)return null;if(t>t0)t0=t;}else{if(t<t0)return null;if(t<t1)t1=t;}}
  return [[a[0]+t0*dx,a[1]+t0*dy],[a[0]+t1*dx,a[1]+t1*dy]];
}
function clippedLines(coords){
  const pts=coords.map(c=>c?project(c):null), lines=[];let current=[];
  for(let i=1;i<pts.length;i++){
    const seg=pts[i-1]&&pts[i]?clipSegment(pts[i-1],pts[i]):null;
    if(!seg){if(current.length>1)lines.push(current);current=[];continue;}
    const [a,b]=seg;const last=current[current.length-1];
    if(!last||Math.hypot(last[0]-a[0],last[1]-a[1])>1){if(current.length>1)lines.push(current);current=[a];}
    current.push(b);
  }
  if(current.length>1)lines.push(current);return lines;
}
const kept=[];
for(const w of ways.values()) {
  // Keep missing refs as line breaks so separate parts of a long way never join.
  const lines=clippedLines(w.coords);
  for(const line of lines){const pts=simplify(line);if(pts.length>=2)kept.push({cls:w.route?7:w.cls,pts});}
}
const priority=cls=>cls===6?-1:(cls===7?6:5-cls);
kept.sort((a,b)=>priority(a.cls)-priority(b.cls));
const chunks=[];
const u32=n=>{const b=Buffer.alloc(4);b.writeUInt32LE(n);return b;};
const i16=n=>Math.max(-32767,Math.min(32767,Math.round(n)));
chunks.push(u32(0)); // no filled polygons in this lightweight PBF extraction
chunks.push(u32(kept.length));
for(const w of kept){const cx=w.pts.reduce((s,p)=>s+p[0],0)/w.pts.length,cy=w.pts.reduce((s,p)=>s+p[1],0)/w.pts.length;
  const rad=Math.min(65535,Math.round(Math.max(...w.pts.map(p=>Math.hypot(p[0]-cx,p[1]-cy)))));
  // Outer features use 2 m units, keeping the full coverage within int16.
  const scale=w.pts.some(p=>Math.abs(p[0])>32760||Math.abs(p[1])>32760)?2:1;
  const h=Buffer.alloc(9);h.writeUInt8(w.cls|(scale===2?128:0));h.writeInt16LE(i16(cx/scale),1);h.writeInt16LE(i16(cy/scale),3);h.writeUInt16LE(Math.ceil(rad/scale),5);h.writeUInt16LE(w.pts.length,7);chunks.push(h);
  const b=Buffer.alloc(w.pts.length*4);w.pts.forEach((p,i)=>{b.writeInt16LE(i16(p[0]/scale),i*4);b.writeInt16LE(i16(p[1]/scale),i*4+2);});chunks.push(b);
}
const map=Buffer.concat(chunks);fs.writeFileSync(path.join(here,'map.bin'),map);
fs.writeFileSync(path.join(here,'..','app','assets','map.bin'),map);
const header=['// Generated from maps/map.bin by build_grenoble_map.mjs.','#pragma once','#include <stdint.h>','',`static const uint32_t MAP_DATA_LEN = ${map.length};`,'static const uint8_t MAP_DATA[] = {'];
for(let i=0;i<map.length;i+=20)header.push([...map.subarray(i,i+20)].map(b=>'0x'+b.toString(16).padStart(2,'0')).join(',')+',');
header.push('};','');fs.writeFileSync(path.join(here,'..','firmware','src','map_data.h'),header.join('\n'));
console.log(`OSM objects: ${JSON.stringify(seen)}`);
console.log(`Véloroutes (relations): ${routes.length}; map features: ${kept.length}; route ways: ${routeIds.size}`);
console.log(`Wrote maps/map.bin and app/assets/map.bin (${map.length.toLocaleString()} bytes), plus firmware/src/map_data.h`);

// Release the large OSM indexes before reading the extract for surfaces.
nodes.clear(); ways.clear(); routes.length=0; kept.length=0; chunks.length=0;
if (globalThis.gc) globalThis.gc();
await import('./add_areas.mjs');

await import('./add_local_paths.mjs');
