# Synthetic test jam (no third-party samples) with ground truth, for CI.
import numpy as np, wave, json, random, sys
SR=44100; rng=np.random.default_rng(7); random.seed(7)
def t_(d): return np.arange(int(SR*d))/SR
def kick(f1=50,f0=160,dec=0.35,click=0.3):
    t=t_(dec*2.2); f=f1+(f0-f1)*np.exp(-t*30); ph=2*np.pi*np.cumsum(f)/SR
    s=np.sin(ph)*np.exp(-t/dec*3)+click*rng.standard_normal(len(t))*np.exp(-t*400); return s
def snare(tone=180,noise=0.8,dec=0.18):
    t=t_(dec*2.5); s=(1-noise)*np.sin(2*np.pi*tone*t)*np.exp(-t*25)
    n=rng.standard_normal(len(t)); F=np.fft.rfft(n); fr=np.fft.rfftfreq(len(n),1/SR); F*=((fr>600)&(fr<8000))*(1+0*fr); n=np.fft.irfft(F,len(n))*2
    return s+noise*n*np.exp(-t/dec*3)*0.6
def clap():
    t=t_(0.35); n=rng.standard_normal(len(t))
    env=sum(np.exp(-np.clip(t-o,0,None)*120)*(t>=o) for o in [0,0.011,0.022])+0.5*np.exp(-np.clip(t-0.03,0,None)*14)*(t>=0.03)
    # bandpass-ish around 1.2 kHz via FFT
    F=np.fft.rfft(n); fr=np.fft.rfftfreq(len(n),1/SR); F*=np.exp(-((fr-1300)/700)**2); n=np.fft.irfft(F,len(n))
    return n/np.max(np.abs(n))*env
def hat(dec=0.05):
    t=t_(max(dec*4,0.04)); n=rng.standard_normal(len(t))
    F=np.fft.rfft(n); fr=np.fft.rfftfreq(len(n),1/SR); F*=(fr>7000); n=np.fft.irfft(F,len(n))
    return n*np.exp(-t/dec)
def wood(f=800):
    t=t_(0.12); return np.sin(2*np.pi*f*t)*np.exp(-t*60)+0.3*np.sin(2*np.pi*f*2.3*t)*np.exp(-t*90)
def pluck(f0):
    t=t_(1.2); return sum(np.sin(2*np.pi*f0*h*t)/h*np.exp(-t*(4+h*2)) for h in range(1,8))
def bell(f0):
    t=t_(2.0); return sum(a*np.sin(2*np.pi*f0*r*t)*np.exp(-t*d) for a,r,d in [(1,1,3),(.6,2.76,5),(.4,5.4,8)])
def vox(f0,dur=0.9):
    t=t_(dur); f=f0*(1+0.02*np.sin(2*np.pi*5.5*t)); ph=np.cumsum(f)/SR
    src=sum(np.sin(2*np.pi*h*ph)/h for h in range(1,40))+0.05*rng.standard_normal(len(t))
    env=np.minimum(1,t/0.05)*np.minimum(1,(dur-t)/0.12)
    S=np.fft.rfft(src*env); fr=np.fft.rfftfreq(len(src),1/SR)
    g=sum(np.exp(-((fr-F)/B)**2) for F,B in [(700,120),(1200,150),(2600,250)])+0.02
    return np.fft.irfft(S*g,len(src))
items=[]
for i in range(10): items.append(("kick",kick(48+rng.uniform(-3,3),150,0.3+rng.uniform(0,0.05))))
for i in range(4): items.append(("kick",kick(60,220,0.15)))
for i in range(5): items.append(("snare",snare(190,0.8)))
for i in range(4): items.append(("snare",clap()))
for i in range(5): items.append(("hat",hat(0.04)))
for i in range(3): items.append(("hat",hat(0.15)))
for f in [700,900,1500]: items.append(("perc",wood(f)))
for f in [110,147,220,294]: items.append(("tonal",pluck(f)))
for f in [523,784]: items.append(("tonal",bell(f)))
for f in [180,220,260]: items.append(("vocal",vox(f)))
random.shuffle(items)
sig=[np.zeros(SR//2)];truth=[];pos=SR//2
# 3 s intro with a loud hit that "skip first" tests can drop
for lab,d in items:
    d=d/np.max(np.abs(d))*rng.uniform(0.4,0.95)
    truth.append(dict(label=lab,start=pos/SR,len=len(d)/SR)); sig.append(d); pos+=len(d)
    g=int(SR*rng.uniform(0.15,0.5)); sig.append(np.zeros(g)); pos+=g
# dense section: must yield nothing
t=t_(4); dense=0.2*np.sin(2*np.pi*55*t)+0.05*rng.standard_normal(len(t)); sig.append(dense); pos+=len(dense)
sig.append(np.zeros(SR))
x=np.concatenate(sig)+rng.standard_normal(pos+SR)[:sum(len(s) for s in sig)]*10**(-80/20)
x=np.clip(x,-1,1).astype(np.float32); st=np.stack([x,x*0.9],1)
w=wave.open(sys.argv[1],'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes((st*32767).astype(np.int16).tobytes()); w.close()
json.dump(truth,open(sys.argv[2],"w"),indent=0); print(len(items),"items",pos/SR,"s")
