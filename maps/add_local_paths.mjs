// Add service roads, footways and steps near Grenoble to the generated map.
// The map has a fixed flash budget. Prefer named ways and nearby geometry.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { pipeline } from 'node:stream/promises';

const here = path.dirname(fileURLToPath(import.meta.url));
globalThis.__dirname = path.join(here, 'tools', 'lib');
const parseOSM = (await import('./tools/osm-pbf-parser.mjs')).default;
const lat0=45.1885, lon0=5.7245, k=6371000*Math.PI/180;
const kx=k*Math.cos(lat0*Math.PI/180), extent=15500, buffer=18000;
const nodes=new Map(), candidates=[];
const kinds={service:8,footway:9,steps:10};
let target=0;
const parser=parseOSM();
parser.on('data', items => {
  for (const e of items) {
    if(e.type==='node') {
      const x=(e.lon-lon0)*kx, y=(e.lat-lat0)*k;
      if(Math.abs(x)<buffer && Math.abs(y)<buffer) nodes.set(e.id,[x,y]);
    } else if(e.type==='way') {
      const tags=e.tags||{}, cls=kinds[tags.highway];
      if(cls===undefined || !e.refs || e.refs.length<2) continue;
      const pts=e.refs.map(id=>nodes.get(id));
      // Never join across missing nodes.
      let part=[];
      const save=()=>{
        if(part.length<2){part=[];return;}
        const distance=Math.min(...part.map(([x,y])=>Math.hypot(x,y)));
        if(distance<=extent) {
          const name=tags.name||'';
          if(name.toLowerCase().includes('moucherotte')) target++;
          candidates.push({cls,pts:part,name,distance});
        }
        part=[];
      };
      for(const p of pts){if(p)part.push(p);else save();}
      save();
    }
  }
});
await pipeline(fs.createReadStream(path.join(here,'grenoble_region.osm.pbf')),parser);
nodes.clear();
function simplify(pts) {
  if(pts.length<3)return pts;
  const keep=new Uint8Array(pts.length);keep[0]=keep[pts.length-1]=1;
  const stack=[[0,pts.length-1]];
  while(stack.length){
    const [a,b]=stack.pop(),[ax,ay]=pts[a],[bx,by]=pts[b];
    const dx=bx-ax,dy=by-ay,len=dx*dx+dy*dy;
    let best=1,idx=-1;
    for(let i=a+1;i<b;i++){
      const [x,y]=pts[i],t=len?Math.max(0,Math.min(1,((x-ax)*dx+(y-ay)*dy)/len)):0;
      const d=(x-ax-t*dx)**2+(y-ay-t*dy)**2;
      if(d>best){best=d;idx=i;}
    }
    if(idx>=0){keep[idx]=1;stack.push([a,idx],[idx,b]);}
  }
  return pts.filter((_,i)=>keep[i]);
}
for(const c of candidates) c.pts=simplify(c.pts);
candidates.sort((a,b)=>{
  const score=c=>c.name.toLowerCase().includes('moucherotte')?-1:
    c.distance*(c.name?0.35:1);
  return score(a)-score(b);
});
const budget=400000, encoded=[];
let used=0, selectedTarget=0;
for(const c of candidates) {
  if(c.pts.length>65535 || c.pts.some(([x,y])=>Math.abs(x)>32760||Math.abs(y)>32760))continue;
  const size=9+4*c.pts.length;
  if(used+size>budget)continue;
  const b=Buffer.alloc(size);
  const cx=c.pts.reduce((s,p)=>s+p[0],0)/c.pts.length;
  const cy=c.pts.reduce((s,p)=>s+p[1],0)/c.pts.length;
  const radius=Math.ceil(Math.max(...c.pts.map(([x,y])=>Math.hypot(x-cx,y-cy))));
  b.writeUInt8(c.cls,0);b.writeInt16LE(Math.round(cx),1);b.writeInt16LE(Math.round(cy),3);
  b.writeUInt16LE(radius,5);b.writeUInt16LE(c.pts.length,7);
  c.pts.forEach(([x,y],i)=>{b.writeInt16LE(Math.round(x),9+4*i);b.writeInt16LE(Math.round(y),11+4*i);});
  encoded.push(b);used+=size;
  if(c.name.toLowerCase().includes('moucherotte')) selectedTarget++;
}
const original=fs.readFileSync(path.join(here,'map.bin'));
let start=4;
for(let i=0;i<original.readUInt32LE(0);i++)start+=9+original.readUInt16LE(start+7)*12;
const count=original.readUInt32LE(start);let pos=start+4;
const old=[];
for(let i=0;i<count;i++){
  const len=9+4*original.readUInt16LE(pos+7);
  if((original[pos]&127)<8)old.push(original.subarray(pos,pos+len));
  pos+=len;
}
const countBuf=Buffer.alloc(4);countBuf.writeUInt32LE(old.length+encoded.length);
const map=Buffer.concat([original.subarray(0,start),countBuf,...encoded,...old]);
fs.writeFileSync(path.join(here,'map.bin'),map);
fs.writeFileSync(path.join(here,'..','app','assets','map.bin'),map);
const lines=['// Generated from maps/map.bin.','#pragma once','#include <stdint.h>','',
  `static const uint32_t MAP_DATA_LEN = ${map.length};`,'static const uint8_t MAP_DATA[] = {'];
for(let i=0;i<map.length;i+=20)lines.push([...map.subarray(i,i+20)].map(b=>'0x'+b.toString(16).padStart(2,'0')).join(',')+',');
lines.push('};','');
fs.writeFileSync(path.join(here,'..','firmware','src','map_data.h'),lines.join('\n'));
console.log(`Petites voies ajoutées : ${encoded.length} / ${candidates.length}, ${used} octets. Moucherotte : ${selectedTarget}.`);
