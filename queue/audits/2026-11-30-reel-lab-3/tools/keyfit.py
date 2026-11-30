"""Second key reading beside music_rank's gate: the take's main key from its whole length, then for each 5 s
window how well that window fits THE MAIN KEY (Krumhansl correlation, relative minor counted the same) against
the window's own best key. A window is 'in key' when the main key's fit is within 0.10 of its best fit, which
counts a I-V or I-IV progression as one key where the 5 s best-key read calls it two.
usage: keyfit.py take.wav ...   -> one JSON line per take"""
import sys, json, numpy as np, librosa
MAJ=np.array([6.35,2.23,3.48,2.33,4.38,4.09,2.52,5.19,2.39,3.66,2.29,2.88]); MIN=np.array([6.33,2.68,3.52,5.38,2.60,3.53,2.54,4.75,3.98,2.69,3.34,3.17])
N=["C","C#","D","Eb","E","F","F#","G","Ab","A","Bb","B"]
def fits(c):
    c=c-c.mean(); out={}
    for i in range(12):
        for p,mo in ((MAJ,"major"),(MIN,"minor")):
            q=np.roll(p,i); q=q-q.mean(); r=float(np.dot(c,q)/(np.linalg.norm(c)*np.linalg.norm(q)+1e-9))
            fam=i if mo=="major" else (i+3)%12; out[fam]=max(out.get(fam,-9),r)
    return out
for p in sys.argv[1:]:
    y,sr=librosa.load(p,sr=22050,mono=True); ch=librosa.feature.chroma_cqt(y=y,sr=sr,hop_length=2048); t=librosa.times_like(ch,sr=sr,hop_length=2048)
    whole=fits(ch.sum(1)); main=max(whole,key=whole.get); rows=[]
    for a in np.arange(0,t[-1]-2.5,5.0):
        f=fits(ch[:,(t>=a)&(t<a+5)].sum(1)); best=max(f.values()); rows.append(round(best-f[main],3))
    inkey=sum(1 for d in rows if d<=0.10)
    print(json.dumps({"file":p.split("/")[-1],"mainFamily":N[main]+" major family","windowsInKey":inkey,"windows":len(rows),"share":round(inkey/len(rows),2),"gaps":rows}))
