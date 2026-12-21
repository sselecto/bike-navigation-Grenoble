// Add simple OSM park and water polygons within the Grenoble area.
// Run after build_grenoble_map.mjs, or independently on a generated map.bin.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { pipeline } from 'node:stream/promises';

const here = path.dirname(fileURLToPath(import.meta.url));
globalThis.__dirname = path.join(here, 'tools', 'lib');
const parseOSM = (await import('./tools/osm-pbf-parser.mjs')).default;
const lat0 = 45.1885, lon0 = 5.7245;
const k = 6371000 * Math.PI / 180;
const kx = k * Math.cos(lat0 * Math.PI / 180);
const nodes = new Map(), areas = [];
const parser = parseOSM();
parser.on('data', items => {
  for (const e of items) {
    if (e.type === 'node') {
      const x = (e.lon - lon0) * kx, y = (e.lat - lat0) * k;
      if (Math.abs(x) < 33000 && Math.abs(y) < 33000) nodes.set(e.id, [x, y]);
    } else if (e.type === 'way') {
      const t = e.tags || {};
      let cls = -1;
      if (t.leisure === 'park' || t.leisure === 'garden' ||
          t.landuse === 'forest' || t.landuse === 'grass' || t.natural === 'wood') cls = 0;
      if (t.natural === 'water' || t.water === 'lake' || t.water === 'reservoir' ||
          t.landuse === 'reservoir') cls = 1;
      if (cls < 0 || !e.refs || e.refs.length < 4 || e.refs[0] !== e.refs.at(-1)) continue;
      const pts = e.refs.slice(0, -1).map(id => nodes.get(id));
      if (pts.some(p => !p) || pts.length > 2000) continue;
      if (pts.some(([x,y]) => Math.abs(x) > 32760 || Math.abs(y) > 32760)) continue;
      areas.push({cls, pts});
    }
  }
});
await pipeline(fs.createReadStream(path.join(here, 'grenoble_region.osm.pbf')), parser);
nodes.clear();

const cross = (a,b,c) => (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]);
function simplify(pts, tolerance) {
  const ring = [...pts, pts[0]], keep = new Uint8Array(ring.length);
  keep[0] = keep[ring.length-1] = 1;
  const stack = [[0,ring.length-1]];
  while (stack.length) {
    const [a,b] = stack.pop(), [ax,ay] = ring[a], [bx,by] = ring[b];
    const dx=bx-ax, dy=by-ay, len=dx*dx+dy*dy;
    let best=tolerance*tolerance, index=-1;
    for (let i=a+1;i<b;i++) {
      const [x,y]=ring[i], t=len ? Math.max(0,Math.min(1,((x-ax)*dx+(y-ay)*dy)/len)) : 0;
      const d=(x-ax-t*dx)**2+(y-ay-t*dy)**2;
      if(d>best){best=d;index=i;}
    }
    if(index>=0){keep[index]=1;stack.push([a,index],[index,b]);}
  }
  const rounded=ring.slice(0,-1).filter((_,i)=>keep[i]).map(([x,y])=>[Math.round(x),Math.round(y)]);
  return rounded.filter((p,i)=>!i || p[0]!==rounded[i-1][0] || p[1]!==rounded[i-1][1]);
}
function triangulate(pts) {
  if(pts.length<3 || pts.length>500) return [];
  let area=0;
  for(let i=0;i<pts.length;i++){const a=pts[i],b=pts[(i+1)%pts.length];area+=a[0]*b[1]-b[0]*a[1];}
  if(area<0)pts.reverse();
  const idx=pts.map((_,i)=>i), out=[];
  while(idx.length>3) {
    let found=false;
    for(let i=0;i<idx.length;i++) {
      const a=idx[(i+idx.length-1)%idx.length], b=idx[i], c=idx[(i+1)%idx.length];
      if(cross(pts[a],pts[b],pts[c])<=0) continue;
      if(idx.some(j=>j!==a&&j!==b&&j!==c&&cross(pts[a],pts[b],pts[j])>=0&&
        cross(pts[b],pts[c],pts[j])>=0&&cross(pts[c],pts[a],pts[j])>=0)) continue;
      out.push([pts[a],pts[b],pts[c]]);idx.splice(i,1);found=true;break;
    }
    if(!found)return [];
  }
  if(idx.length===3&&cross(pts[idx[0]],pts[idx[1]],pts[idx[2]])>0)
    out.push(idx.map(i=>pts[i]));
  return out;
}
const prepared=[];
for(const a of areas) {
  const pts=simplify(a.pts,3), triangles=triangulate(pts);
  if(!triangles.length)continue;
  const cx=Math.round(pts.reduce((s,p)=>s+p[0],0)/pts.length);
  const cy=Math.round(pts.reduce((s,p)=>s+p[1],0)/pts.length);
  const radius=Math.ceil(Math.max(...pts.map(([x,y])=>Math.hypot(x-cx,y-cy))));
  if(radius <= 65535) prepared.push({...a,triangles,cx,cy,radius});
}
prepared.sort((a,b)=>Math.hypot(a.cx,a.cy)-Math.hypot(b.cx,b.cy));
let bytes=0;
const selected=[];
for(const a of prepared) {
  const size=9+a.triangles.length*12;
  if(bytes+size>1200000)continue;
  bytes+=size;selected.push(a);
}
selected.sort((a,b)=>a.cls-b.cls || b.radius-a.radius);
const areaData=Buffer.alloc(4+bytes);areaData.writeUInt32LE(selected.length,0);
let offset=4;
for(const a of selected) {
  areaData.writeUInt8(a.cls,offset);areaData.writeInt16LE(a.cx,offset+1);
  areaData.writeInt16LE(a.cy,offset+3);areaData.writeUInt16LE(a.radius,offset+5);
  areaData.writeUInt16LE(a.triangles.length,offset+7);offset+=9;
  for(const tri of a.triangles)for(const [x,y] of tri){
    areaData.writeInt16LE(x,offset);areaData.writeInt16LE(y,offset+2);offset+=4;
  }
}
const original=fs.readFileSync(path.join(here,'map.bin'));
let start=4;
for(let i=0;i<original.readUInt32LE(0);i++)start+=9+original.readUInt16LE(start+7)*12;
const map=Buffer.concat([areaData,original.subarray(start)]);
fs.writeFileSync(path.join(here,'map.bin'),map);
fs.writeFileSync(path.join(here,'..','app','assets','map.bin'),map);
const lines=['// Generated from maps/map.bin.','#pragma once','#include <stdint.h>','',
  `static const uint32_t MAP_DATA_LEN = ${map.length};`,'static const uint8_t MAP_DATA[] = {'];
for(let i=0;i<map.length;i+=20)lines.push([...map.subarray(i,i+20)].map(b=>'0x'+b.toString(16).padStart(2,'0')).join(',')+',');
lines.push('};','');
fs.writeFileSync(path.join(here,'..','firmware','src','map_data.h'),lines.join('\n'));
console.log(`Surfaces ajoutées : ${selected.length}, ${bytes} octets. Carte : ${map.length} octets.`);
