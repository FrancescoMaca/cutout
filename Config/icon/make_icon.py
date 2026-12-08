from PIL import Image, ImageDraw, ImageFilter, ImageChops
import math
S=4  # supersample
W=1024*S
def sc(v): return int(v*S)
def squircle_mask(size,n=5.0):
    m=Image.new('L',(W,W),0)
    r=size/2*S; c=W/2
    pts=[]
    for i in range(720):
        t=2*math.pi*i/720
        ct,st=math.cos(t),math.sin(t)
        x=c+r*math.copysign(abs(ct)**(2/n),ct)
        y=c+r*math.copysign(abs(st)**(2/n),st)
        pts.append((x,y))
    ImageDraw.Draw(m).polygon(pts,fill=255)
    return m
sq=squircle_mask(824)
# background: diagonal gradient
def lerp(a,b,t): return tuple(int(a[i]+(b[i]-a[i])*t) for i in range(3))
bg=Image.new('RGB',(W,W))
px=bg.load()
g=Image.linear_gradient('L').resize((W,W))  # top->bottom
# build diagonal via small image then resize
small=Image.new('RGB',(256,256))
sp=small.load()
c1,c2,c3=(34,40,92),(112,64,208),(255,112,160)
for y in range(256):
    for x in range(256):
        t=(0.35*x+0.65*y)/(256)
        t=min(max(t,0),1)
        sp[x,y]=lerp(c1,c2,t/0.55) if t<0.55 else lerp(c2,c3,(t-0.55)/0.45)
bg=small.resize((W,W),Image.BICUBIC)
# soft light bloom near top center
bloom=Image.new('L',(W,W),0)
ImageDraw.Draw(bloom).ellipse([sc(212),sc(60),sc(812),sc(520)],fill=110)
bloom=bloom.filter(ImageFilter.GaussianBlur(sc(90)))
bg=Image.composite(Image.new('RGB',(W,W),(150,170,255)),bg,bloom)
# island mask
top=100; cx=512; iw=560; ih=280; rad=110; ear=44
x0=cx-iw//2; x1=cx+iw//2
isl=Image.new('L',(W,W),0); d=ImageDraw.Draw(isl)
d.rounded_rectangle([sc(x0),sc(top-60),sc(x1),sc(top+ih)],radius=sc(rad),fill=255)
d.rectangle([sc(x0),sc(top-60),sc(x1),sc(top+rad)],fill=255)
for sx,ex in ((x0-ear,x0),(x1,x1+ear)):
    d.rectangle([sc(sx),sc(top),sc(ex),sc(top+ear)],fill=255)
d.ellipse([sc(x0-2*ear),sc(top),sc(x0),sc(top+2*ear)],fill=0)
d.ellipse([sc(x1),sc(top),sc(x1+2*ear),sc(top+2*ear)],fill=0)
# keep only below the squircle top edge
isl=ImageChops.multiply(isl,sq)
# glow around island
glow=isl.filter(ImageFilter.GaussianBlur(sc(26)))
glowcol=Image.new('RGB',(W,W),(120,220,255))
img=bg.copy()
gm=ImageChops.multiply(glow.point(lambda v:int(v*0.85)),sq)
img=Image.composite(glowcol,img,gm)
# drop shadow of island
sh=isl.filter(ImageFilter.GaussianBlur(sc(18))); sh=ImageChops.offset(sh,0,sc(14))
sh=ImageChops.multiply(sh.point(lambda v:int(v*0.5)),sq)
img=Image.composite(Image.new('RGB',(W,W),(10,8,30)),img,sh)
# island body with vertical gradient black
body=Image.new('RGB',(W,W),(8,8,12))
bd=ImageDraw.Draw(body)
img=Image.composite(body,img,isl)
# island content
d=ImageDraw.Draw(img)
ay=top+ih/2+10
# artwork tile
ax0=x0+62; ar=118
art=Image.new('RGB',(sc(ar),sc(ar)))
ap=art.load()
for y in range(sc(ar)):
    for x in range(sc(ar)):
        t=(x+y)/(2*sc(ar))
        ap[x,y]=lerp((255,150,90),(255,60,140),t)
am=Image.new('L',(sc(ar),sc(ar)),0)
ImageDraw.Draw(am).rounded_rectangle([0,0,sc(ar)-1,sc(ar)-1],radius=sc(30),fill=255)
img.paste(art,(sc(ax0),sc(ay-ar/2)),am)
# little highlight on tile
d.ellipse([sc(ax0+ar*0.28),sc(ay-ar*0.22),sc(ax0+ar*0.72),sc(ay+ar*0.22)],outline=(255,255,255),width=sc(9))
# equalizer bars
heights=[58,104,150,84,122]
bx=x1-60-5*20-4*14
for i,h in enumerate(heights):
    xx=bx+i*34
    d.rounded_rectangle([sc(xx),sc(ay-h/2),sc(xx+20),sc(ay+h/2)],radius=sc(10),fill=(255,255,255) if i%2==0 else (150,235,255))
# clip to squircle with transparency
out=img.convert('RGBA'); out.putalpha(sq)
# shadow under the whole tile
shadow=Image.new('RGBA',(W,W),(0,0,0,0))
sm=sq.filter(ImageFilter.GaussianBlur(sc(14))); sm=ImageChops.offset(sm,0,sc(10)).point(lambda v:int(v*0.35))
shadow.paste((0,0,0,255),(0,0),sm)
final=Image.alpha_composite(shadow,out).resize((1024,1024),Image.LANCZOS)
final.save('AppIcon-1024.png')
