const Hand=(()=>{const STOW={"fl": [-1.7, 134.9, -121.1], "fr": [12.4, 11.6, -125.1]},MID=[[0.0, 153.0, 260.0, 0.0, 0.0], [-0.43, 147.4, 268.9, 5.6, -8.9], [-1.13, 141.8, 277.9, 11.2, -17.9], [-1.9, 136.1, 286.7, 16.9, -26.7], [-2.38, 130.0, 295.3, 23.0, -35.3], [-2.48, 123.9, 303.9, 29.1, -43.9], [-1.97, 117.9, 312.7, 35.1, -52.7], [1.58, 112.2, 321.5, 40.8, -61.5], [6.47, 106.4, 330.3, 46.6, -70.3], [11.1, 102.5, 340.0, 50.5, -80.0], [17.29, 99.9, 350.2, 53.1, -90.2], [21.27, 97.4, 360.4, 55.6, -100.4], [22.98, 95.9, 370.9, 57.1, -110.9], [25.01, 94.7, 381.3, 58.3, -121.3], [25.83, 93.4, 391.8, 59.6, -131.8], [26.24, 92.3, 402.3, 60.7, -142.3], [26.65, 91.4, 412.8, 61.6, -152.8], [26.81, 90.4, 423.3, 62.6, -163.3], [26.81, 89.5, 433.8, 63.5, -173.8], [26.81, 88.5, 444.3, 64.5, -184.3], [26.81, 87.6, 454.8, 65.4, -194.8], [26.81, 86.6, 465.3, 66.4, -205.3], [26.81, 85.7, 475.8, 67.3, -215.8], [26.81, 84.7, 486.3, 68.3, -226.3], [26.81, 83.7, 496.9, 69.3, -236.9]],ROT={fl:[11.5,-7.5,102,243],fr:[-11.5,11.5,221,311],fm:[4,-2.9,150,251]};
const mix=(a,b,t)=>a+(b-a)*t,cl=t=>Math.max(0,Math.min(1,t)),ss=t=>{t=cl(t);return t*t*(3-2*t)};
// The radar dish: ten ribs that open like an umbrella. Their length never changes, only the angles
function dish(o1,o2,ext){const N=10,D=Math.PI/180,C=Math.cos(14*D),V=Math.sin(14*D),LG=46,t1=mix(9,66,o1)*D,t2=mix(-25,40,o2)*D;
 const R=[23],A=[0];R[1]=R[0]+LG*Math.sin(t1);A[1]=LG*Math.cos(t1);R[2]=R[1]+LG*Math.sin(t2);A[2]=A[1]+LG*Math.cos(t2);
 const pt=(i,k)=>{const f=(k+.5)/N*2*Math.PI;return[R[i]*Math.cos(f),A[i]*C-R[i]*Math.sin(f)*V,A[i]*V+R[i]*Math.sin(f)*C]},q=[];
 for(let i=0;i<2;i++)for(let k=0;k<N;k++){const p=[pt(i,k),pt(i,k+1),pt(i+1,k+1),pt(i+1,k)];let a=0;p.forEach((u,j)=>{const v=p[(j+1)%4];a+=u[0]*v[1]-v[0]*u[1]});
  const m=Math.cos((k+1)/N*2*Math.PI),out=a<0,sd=m<-.5?0:m>.5?2:1;q.push({z:p.reduce((s,u)=>s+u[2],0),out,d:'M'+p.map(u=>u[0].toFixed(1)+' '+u[1].toFixed(1)).join('L')+'Z',f:out?['#ffe47a','#fcc51d','#cf870b'][sd]:i?['#d3cecf','#f6f3f1','#e6e1e0'][sd]:['#8f898f','#a39da0','#b5afb0'][sd]})}
 q.sort((a,b)=>a.z-b.z);const dr=l=>l.map(s=>`<path d="${s.d}" fill="${s.f}" stroke="#07080c" stroke-width="2.4" stroke-linejoin="round"/>`).join('');
 const tip=mix(48,96,ext),st=[2,7,9].map(k=>{const u=pt(1,k);return`M${u[0].toFixed(1)} ${u[1].toFixed(1)}L0 ${tip}`}).join('')+`M0 0V${tip}`;
 return`<path d="${q.map(s=>s.d).join('')}" fill="#07080c" stroke="#07080c" stroke-width="11" stroke-linejoin="round"/>`+dr(q.filter(s=>!s.out))+`<path d="${st}" fill="none" stroke="#07080c" stroke-width="7" stroke-linecap="round"/><path d="${st}" fill="none" stroke="#55637f" stroke-width="2"/><path d="M-10 ${tip-4}L0 ${tip-14}L10 ${tip-4}V${tip+9}L0 ${tip+19}L-10 ${tip+9}Z" fill="#d0472a" stroke="#07080c" stroke-width="5" stroke-linejoin="round"/><path d="M-6 ${tip-3}L0 ${tip-9}V${tip+7}H-6Z" fill="#ff9b78"/>`+dr(q.filter(s=>s.out))}
// p: 0 open, 1 closed, 2 folded away
function pose(el,p,T=el.dataset.t||'st'){const c=cl(p),u=cl(p-1),w=cl(p-2),$=q=>el.querySelector(q);
 for(const k of['fl','fr']){const r=ROT[k],s=STOW[k],e=ss(u/.92);
  $('.'+k).setAttribute('transform',`translate(${s[1]*e} ${s[2]*e}) rotate(${mix(mix(r[0],r[1],c),s[0],e)} ${r[2]} ${r[3]})`);$('.'+k).style.visibility=u>=1?'hidden':''}
 const v=cl((u-.06)/.82)*(MID.length-1),i=Math.min(MID.length-2,Math.floor(v)),f=v-i,m=MID[i].map((x,j)=>mix(x,MID[i+1][j],f)),r=ROT.fm;
 $('.fm').setAttribute('transform',`translate(${m[3]} ${m[4]}) rotate(${m[0]} ${m[1]} ${m[2]}) rotate(${mix(r[0],r[1],c)*(1-ss(u*5))} ${r[2]} ${r[3]})`);
 $('.fm').style.visibility=u>=.9?'hidden':'';
 $('.whole').style.display=w>0?'none':'';$('.split').style.display=w>0?'':'none';
 for(const[k,a]of[['ll',-1],['lr',1]]){const dp=a*(6*ss(w/.35)-3*ss((w-.35)/.65)),dq=-66*ss((w-.12)/.88)+3*ss(w/.2);
  $('.'+k).setAttribute('transform',`translate(${.857*dp-.515*dq} ${.515*dp+.857*dq})`);$('.'+k).style.visibility=w>=1?'hidden':''}
 // 3..4 the stamp comes out, 4..5 it stamps: raise -> hold -> slam -> press -> lift. .40 = contact
 const HIT=.4,e=cl(p-3),t=cl(p-4),s=t-HIT,up=ss(t/.27),dn=cl((t-.32)/.08)**2,back=ss((t-.56)/.36);
 const L=t<=0?ss(e):t<HIT?mix(1,2.9,up)*(1-dn):back,tilt=t<HIT?9*up*(1-dn):-5*(1-back);
 const press=s<0?0:s<.12?1:1-ss((s-.12)/.1),k=20*press,sh=s<0?0:Math.exp(-s*13)*Math.sin(s*95);
 const [hx,hy]=$('.all').dataset.h.split(' ').map(Number),r31=-31*ss((e-.5)/.42);
 $('.all').setAttribute('transform',`translate(${14*L-.515*k+3*sh} ${-36*L+.857*k+5*sh}) rotate(${tilt} ${hx} ${hy})`);
 $('.tool').setAttribute('transform',`translate(0 ${mix(-121,78,ss(e))-k})`);$('.tool').style.visibility=T=='st'&&e>0?'':'hidden';$('.shade').style.opacity=e>0?.38:0;
 $('.pad').setAttribute('transform',`rotate(${r31-(t>0?tilt:0)}) translate(0 93) scale(${1+.16*press} ${1-.2*press}) translate(0 -93)`);
 $('.fld').style.opacity=T=='st'?ss((e-.6)/.4):0;$('.fld').setAttribute('transform',`translate(${4*sh} ${9*sh+5*press})`);
 $('.ink').setAttribute('r',s<0?0:460*cl(s/.2));
 const ry=$('.rays'),g=cl(s/.26);ry.style.opacity=s<0||g>=1?0:1-g*g;ry.setAttribute('transform',ry.getAttribute('transform').replace(/ scale.*|$/,` scale(${.75+.75*Math.sqrt(g)})`));
 // Hammer: 3..4 comes out folded -> opens -> raised and waiting; 4..5 slams and is raised again. .22 = contact
 const hm=T=='hm',B=$('.btn');$('.ham').style.visibility=hm&&e>0?'':'hidden';B.style.opacity=hm?ss((e-.5)/.4):0;
 if(hm){const H=.22,s=t-H,out=ss(e/.36),un=ss((e-.32)/.2),up=ss((e-.34)/.4),pop=v=>{v=cl(v);return v>=1?1:ss(v)+.16*Math.sin(Math.PI*v)*v},mH=pop((e-.46)/.18),mF=pop((e-.54)/.2),mB=pop((e-.64)/.18),mW=pop((e-.74)/.26),pre=ss(t/.1),lift=ss((t-.52)/.42);
  const arm=t<H?cl((t-.09)/.1)**2:1-lift,wh=t<H?cl((t-.11)/.11)**3:1-lift,x=t<H?pre:1-lift;
  const press=s<0?0:s<.16?1:1-ss((s-.16)/.1),sh=s<0?0:Math.exp(-s*8)*Math.sin(s*80);
  const tilt=mix(20*up+4*x*(1-arm)*(t<H?1:0),0,arm),rel=mix(68*up+7*x*(t<H?1:0),59,wh);
  $('.all').setAttribute('transform',`translate(${5*sh} ${9*sh+15*press}) rotate(${tilt} 400 20)`);
  $('.ham').setAttribute('transform',`translate(0 ${mix(-208,60,out)})`);
  $('.hdl').setAttribute('transform',`rotate(${rel})`);
  $('.hin').setAttribute('transform',`translate(0 ${34*mH})`);
  $('.hhd').setAttribute('transform',`translate(0 ${100+34*mH}) rotate(${90*(1-un)}) scale(1.2) translate(77 0) scale(${1-.12*press} ${1+.1*press}) translate(-77 0)`);
  el.querySelectorAll('.hF').forEach(g=>g.setAttribute('transform',`translate(${18*mF} 0)`));$('.hK').setAttribute('transform',`translate(${-9*mF} 0)`);
  for(const[k,d]of[['bU',-23],['bL',23],['sU',-20],['sL',20],['kU',-15],['kL',15]])$('.'+k).setAttribute('transform',`translate(0 ${d*mB})`);
  $('.wL').setAttribute('transform',`translate(48 24) rotate(${-90*mW})`);$('.wU').setAttribute('transform',`translate(48 -24) rotate(${90*mW})`);
  const fl=t>.07&&s<.03?ss((t-.07)/.06):s<0?0:cl(1-(s-.03)/.06);$('.fire').style.opacity=fl>0?1:0;$('.fire').setAttribute('transform',`translate(-9 0) translate(-55 0) scale(${fl} ${.6+.4*fl}) translate(55 0)`);
  const [bx,by]=B.dataset.c.split(' ').map(Number),bn=s>.16?Math.exp(-(s-.16)*14)*Math.sin((s-.16)*45)*.14:0;
  B.setAttribute('transform',`translate(${-6*sh} ${11*sh})`);$('.bsq').setAttribute('transform',`translate(${bx} ${by+62}) scale(${1+.07*press} ${1-.242*press+bn}) translate(${-bx} ${-by-62})`);
  $('.bf').setAttribute('fill',s>=0&&s<.5?'#2c62cc':'#3f7cf0');
  const hr=$('.hray'),g=cl(s/.3);hr.style.opacity=s<0||g>=1?0:1-g*g;hr.setAttribute('transform',hr.getAttribute('transform').replace(/ scale.*|$/,` scale(${.7+.55*Math.sqrt(g)})`))}
 // Radar: 3..4 comes out closed -> opens -> antenna up; 4..5 sweeps right, sweeps left, locks on, back to the middle
 const rd=T=='rd',G=$('.tgt');$('.rad').style.visibility=rd&&e>0?'':'hidden';G.style.opacity=rd?ss((e-.6)/.35):0;
 if(rd){const pop=v=>{v=cl(v);return v>=1?1:ss(v)+.14*Math.sin(Math.PI*v)*v},out=ss(e/.42),up=ss((e-.36)/.45),FD=.62;
  const a=t<.24?mix(0,-29,ss(t/.24)):t<FD?mix(-29,30,ss((t-.24)/(FD-.24))):t<.84?30:mix(30,0,ss((t-.84)/.16)),on=t<=0?0:ss(t/.06)*(1-ss((t-FD)/.05)),f=t-FD;
  $('.all').setAttribute('transform',`translate(${14*up} ${-14*up}) rotate(${14*up+a*.1} 400 20)`);
  $('.rad').setAttribute('transform',`translate(0 ${mix(-152,50,out)})`);$('.rdh').setAttribute('transform',`rotate(${a*.9})`);
  $('.dish').innerHTML=dish(pop((e-.4)/.34),pop((e-.5)/.36),pop((e-.74)/.26));
  $('.beam').style.opacity=on;el.querySelectorAll('.arc').forEach((g,i)=>{const v=((f>0?FD:t)*5+i/3)%1,rr=mix(26,140,v),w=.36;g.setAttribute('d',`M${-rr*Math.sin(w)} ${122+rr*Math.cos(w)}A${rr} ${rr} 0 0 0 ${rr*Math.sin(w)} ${122+rr*Math.cos(w)}`);g.style.opacity=Math.sin(Math.PI*v)});
  const lk=pop(f/.09);$('.pb').setAttribute('fill',f>0?'#3f7cf0':'#4a5876');$('.lk').style.opacity=f>0?1:0;$('.lk').setAttribute('transform',`scale(${mix(1.7,1,lk)}) rotate(${mix(40,0,lk)})`);
  const g=cl(f/.2);$('.pg').style.opacity=f>0?1-g:0;$('.pg').setAttribute('r',34+44*Math.sqrt(g))}
 const mc=$('.mc');if(u>0)mc.setAttribute('clip-path',mc.dataset.c);else mc.removeAttribute('clip-path');
 const o=Math.min(ss(u/.12),ss((1-u)/.12));
 el.querySelectorAll('.sx').forEach(l=>l.style.opacity=u>0?0:1);
 for(const q of['.slot','.over'])$(q).style.opacity=u>0?1:0;
 el.querySelectorAll('.lid').forEach(l=>{l.setAttribute('transform',`translate(0 ${-17*(1-o)}) scale(1 ${Math.max(.01,o)})`);l.style.opacity=o>.02?1:0});
 el.querySelectorAll('.slit').forEach(l=>l.style.opacity=ss((u-.9)/.1))}

const init=el=>{el.querySelectorAll('.mc').forEach(m=>m.dataset.c=m.getAttribute('clip-path'));pose(el,0)};return{pose,init}})();
