// node shapes.mjs <before|after> : the draft 1 bonnet and two other blended shapes, under the reel's studio light.
import { writeFileSync } from "node:fs";
const R="/Users/dzearing/git/photonz/Scripts/";
const { connect } = await import(R+"reel-mcp.mjs");
const g = await import(R+"sports-car/geometry.mjs");
const tag=process.argv[2], only=process.argv[3]?.split(",");
const W=1280,H=720;
const bx=g.stations(1.69,0.55,0.12), bs=(x)=>g.centreSection(x,0.596,0.60);
const fx=g.stations(1.69,0.91,0.12), fs=(x)=>g.upperSection(x,{inner:0.60});
// a boat hull, upside down: five sections of nine points, sharp gunwales
const hx=[-1.2,-0.7,-0.1,0.5,1.0], hw=[0.30,0.46,0.5,0.40,0.16], hh=[0.30,0.38,0.40,0.36,0.24];
const hs=(x)=>{const i=hx.indexOf(x);const p=[];for(let k=0;k<=12;k++){const a=Math.PI*k/12;p.push([hw[i]*Math.cos(a),0.1+hh[i]*Math.sin(a)]);}return p;};
const SH={
 bonnet:{xs:bx,at:bs,color:"#052433",tip:30,swing:-55},
 fender:{xs:fx,at:fs,color:"#052433",tip:18,swing:-35},
 hull:{xs:hx,at:hs,color:"#4A0A06",tip:22,swing:-40},
};
const ph=await connect("bands"); const {call}=ph;
for(const [name,s] of Object.entries(SH)){ if(only&&!only.includes(name))continue;
  const made=(await call("new_video",{width:W,height:H,seconds:2})).json; const doc=made.video?.id??made.document??made.id; const on=(e)=>({document:doc,...e});
  const secs=s.xs.map(x=>s.at(x).map(([z,y])=>[x,y,z]));
  const through=g.pathThrough(s.xs,s.at);
  let a=(await call("model_solid",on({name,part:name,color:s.color,material:"glossy-plastic",frame:{x:W*.1,y:H*.15,width:W*.8,height:H*.7},steps:[...secs.map(points=>({draw:"polygon",on:"air",points})),{drawPath:through}]}))).json;
  const f=a.body.faces; const first=f.find(q=>Math.abs(q.center[0]-s.xs[0])<0.005)??f[0]; const path=(a.paths??a.body.paths).at(-1).id;
  try{ const b=(await call("model_solid",on({layer:a.layer,part:name,steps:[{followPath:{profile:first.id,path}}]}))).json; console.log(name,"ok",JSON.stringify(b.body?.sweeps??b.sweeps??"").slice(0,300)); }
  catch(e){console.log(name,"REFUSED",e.message.slice(-300));continue;}
  const layer=a.layer;
  const back=(await call("add_shape",on({shape:"rectangle",name:"Cyc",fill:"#000000",frame:{x:0,y:0,width:W,height:H},seconds:0,lengthSeconds:2}))).json;
  await call("run_command",on({command:"send_to_back",arguments:{layers:[back.layer??back.id??back.layers?.[0]]}})).catch(e=>console.log(e.message.slice(-100)));
  await call("set_light",on({on:true,kind:"window",angle:100,altitude:75,softness:.9,strength:.75,haze:0,dust:0,window:0,shafts:0,floor:"glossy",floorColor:"#000000",floorSweep:1,environment:"studio",environmentStrength:.6,environmentTurn:180,rim:true,rimAngle:300,rimAltitude:30,rimStrength:.5,rimColor:"#DCE6FF",shadowColor:"#000000"})).catch(e=>console.log(e.message.slice(-200)));
  await call("set_layer",on({layer,tip:0,swing:s.swing})); await call("fly_camera",on({bank:0,arc:0,stops:[0,2].map(seconds=>({seconds,layer,tip:s.tip,fill:s.fill??0.95}))}));
  const {image}=await call("render_picture",on({maxSize:W})); writeFileSync(`/tmp/bands/${name}-${tag}.png`,Buffer.from(image.data,"base64"));
  if(tag==="final"){ await call("export",on({format:"mp4",path:`/tmp/bands/${name}-export.mp4`,size:"720p",quality:"high"}),550000).then(r=>console.log("exported",JSON.stringify(r.json).slice(0,200))).catch(e=>console.log(e.message.slice(-300))); }
}
ph.close();
