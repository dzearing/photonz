import sys, wave, subprocess, numpy as np
def read(p):
    if not p.endswith('.wav'):
        raw = subprocess.run(['ffmpeg','-v','error','-i',p,'-f','s16le','-ac','2','-ar','44100','-'],capture_output=True).stdout
        return np.frombuffer(raw,dtype='<i2').astype(np.float64).reshape(-1,2)/32768, 44100
    w=wave.open(p); n=w.getnframes(); c=w.getnchannels(); sw=w.getsampwidth()
    a=np.frombuffer(w.readframes(n),dtype={2:'<i2',4:'<i4'}[sw]).astype(np.float64)/(2**(8*sw-1))
    return a.reshape(-1,c), w.getframerate()
print(f"{'file':42s} {'rms':>6s} {'peak':>5s} {'crest':>5s} {'LRA':>5s} {'>8k':>6s} {'>12k':>6s} {'>16k':>6s} {'cut-40':>6s} {'side':>5s}")
for p in sys.argv[1:]:
    y,sr=read(p); y=y[:int(30*sr)]; m=y.mean(1)
    rms=20*np.log10(np.sqrt(np.mean(m**2))+1e-12); pk=20*np.log10(np.abs(y).max()+1e-12)
    # short-term loudness range proxy: 3 s RMS windows, 95th-10th percentile
    w=int(3*sr); st=[20*np.log10(np.sqrt(np.mean(m[i:i+w]**2))+1e-12) for i in range(0,len(m)-w,int(sr))]
    lra=np.percentile(st,95)-np.percentile(st,10)
    # crest per 50 ms (micro dynamics: overcompression shows low)
    b=int(0.05*sr); seg=m[:len(m)//b*b].reshape(-1,b); cr=np.median(20*np.log10(np.abs(seg).max(1)/(np.sqrt((seg**2).mean(1))+1e-12)+1e-12))
    n=8192; frames=m[:len(m)//n*n].reshape(-1,n)*np.hanning(n); P=(np.abs(np.fft.rfft(frames,axis=1))**2).mean(0); f=np.fft.rfftfreq(n,1/sr)
    tot=P[f>40].sum(); sh=lambda lo: 10*np.log10(P[f>lo].sum()/tot+1e-15)
    ref=10*np.log10(P[(f>200)&(f<2000)].mean()); db=10*np.log10(P+1e-20)
    above=np.where((db>ref-40)&(f>2000))[0]; cut=f[above[-1]] if len(above) else 0
    side=10*np.log10(np.mean(((y[:,0]-y[:,1])/2)**2)/np.mean(m**2)+1e-12)
    print(f"{p.split('/')[-1][:42]:42s} {rms:6.1f} {pk:5.1f} {cr:5.1f} {lra:5.1f} {sh(8000):6.1f} {sh(12000):6.1f} {sh(16000):6.1f} {cut/1000:5.1f}k {side:5.1f}")
