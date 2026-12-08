import sys, numpy as np
sys.path.insert(0, '.')
import shape
SR=shape.SR; seconds=8.0; n=int(seconds*SR); t=np.arange(n)/SR
notes=[440.0, 554.37, 659.26]
x=sum(np.sin(2*np.pi*f*t) for f in notes)*0.2
out=np.stack([x,x])
specs=[shape._stft(out[0]), shape._stft(out[1])]
frames=len(specs[0]); G=np.ones((frames,1)); pm=np.zeros((frames,1))
beat=0.5; at=4.0
G=np.ones(specs[0].shape); pm=np.zeros(specs[0].shape)
y=shape.ring_out(out.copy(), specs, G, pm, at, beat, 0.2, np.random.default_rng(1), with_impact=True)
m=y.mean(0); N=8192; Z=N*8; f=np.fft.rfftfreq(Z,1/SR)
for tt in np.arange(3.6, seconds-0.25, 0.25):
    a=int(tt*SR); seg=m[a:a+N]; S=np.abs(np.fft.rfft(seg*np.hanning(N),Z))
    row=[]
    for tg in notes:
        k=np.where((f>tg*0.97)&(f<tg*1.03))[0]; i=k[np.argmax(S[k])]; row.append(f"{1200*np.log2(f[i]/tg):+5.0f}c")
    b=(f>60)&(f<4000)
    print(f"{tt:4.2f}s {20*np.log10(np.sqrt(np.mean(seg**2))+1e-9):6.1f}dB  cents off A/C#/E: "+" ".join(row)+f"  centroid {(S[b]*f[b]).sum()/S[b].sum():5.0f}")
