import sys, wave, numpy as np
def read(p):
    w=wave.open(p); a=np.frombuffer(w.readframes(w.getnframes()),'<i2').astype(float)/32768; return a.reshape(-1,w.getnchannels()).mean(1), w.getframerate()
NAMES='C C# D D# E F F# G G# A A# B'.split()
print(f"{'file':22s} {'onsets':>6s} {'f0(note,cents)':>16s} {'drift¢':>6s} {'>8k':>6s} {'cut-40':>6s} {'tail dB':>7s}")
for p in sys.argv[1:]:
    x,sr=read(p); hop=512
    env=np.array([np.sqrt(np.mean(x[i:i+1024]**2)) for i in range(0,len(x)-1024,hop)])
    db=20*np.log10(env+1e-9); rise=np.diff(db)
    ons=np.where((rise>6)&(db[1:]>db.max()-30))[0]; ons=[o for i,o in enumerate(ons) if i==0 or o-ons[i-1]>8]
    n=8192; f=np.fft.rfftfreq(n*4,1/sr); fr=[]
    pk=np.argmax(env)*hop
    for a in range(pk+2048, min(len(x)-n, pk+sr*2), 2048):
        S=np.abs(np.fft.rfft(x[a:a+n]*np.hanning(n),n*4)); b=(f>60)&(f<1200)
        if S[b].max()< S.max()*0.05: continue
        fr.append(f[b][np.argmax(S[b])])
    if fr:
        mid=np.median(fr); midi=69+12*np.log2(mid/440); nn=int(round(midi)); note=f"{NAMES[nn%12]}{nn//12-1} {100*(midi-nn):+.0f}"
        drift=1200*np.log2(np.percentile(fr,90)/np.percentile(fr,10))
    else: note,drift='-',0
    P=(np.abs(np.fft.rfft(x[:len(x)//n*n].reshape(-1,n)*np.hanning(n),axis=1))**2).mean(0); ff=np.fft.rfftfreq(n,1/sr)
    hf=10*np.log10(P[ff>8000].sum()/P[ff>40].sum()); ref=10*np.log10(P[(ff>200)&(ff<2000)].mean()); d=10*np.log10(P+1e-20)
    ab=np.where((d>ref-40)&(ff>2000))[0]; cut=ff[ab[-1]]/1000 if len(ab) else 0
    tail=20*np.log10(np.sqrt(np.mean(x[-sr//2:]**2))+1e-9)-20*np.log10(env.max())
    print(f"{p.split('/')[-1][:22]:22s} {len(ons):6d} {note:>16s} {drift:6.0f} {hf:6.1f} {cut:5.1f}k {tail:7.1f}")
