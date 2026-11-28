from PIL import Image, ImageDraw, ImageFont
S=4096  # supersample
def doc_icon(size_px, bg=True, scale=0.78):
    img=Image.new('RGBA',(S,S),(0,0,0,0))
    d=ImageDraw.Draw(img)
    if bg:
        d.rounded_rectangle([0,0,S-1,S-1], radius=int(S*0.22), fill=(255,255,255,255))
    # document box
    h=S*scale; w=h*0.78
    x0=(S-w)/2; y0=(S-h)/2; x1=x0+w; y1=y0+h
    r=w*0.16; fold=w*0.36; gap=w*0.07
    black=(17,17,17,255)
    from PIL import ImageChops
    fold=w*0.34; g=w*0.075; rf=w*0.10; big=S
    fx0=x1-fold; fy1=y0+fold
    body=Image.new('L',(S,S),0); ImageDraw.Draw(body).rounded_rectangle([x0,y0,x1,y1],radius=r,fill=255)
    hole=Image.new('L',(S,S),0); ImageDraw.Draw(hole).rounded_rectangle([fx0-g,y0-big,x1+big,fy1+g],radius=rf+g,fill=255)
    body=ImageChops.subtract(body,hole)
    fp=Image.new('L',(S,S),0); ImageDraw.Draw(fp).rounded_rectangle([fx0,y0-big,x1+big,fy1],radius=rf,fill=255)
    tri=Image.new('L',(S,S),0); ImageDraw.Draw(tri).polygon([(fx0,y0),(fx0,fy1+5),(x1+5,fy1+5)],fill=255)
    box=Image.new('L',(S,S),0); ImageDraw.Draw(box).rectangle([fx0,y0,x1,fy1],fill=255)
    fp=ImageChops.multiply(ImageChops.multiply(fp,tri),box)
    mask=ImageChops.lighter(body,fp)
    img.paste(Image.new('RGBA',(S,S),black),(0,0),mask)
    # PDF text
    f=ImageFont.truetype('C:/Windows/Fonts/arialbd.ttf', int(w*0.30))
    t='PDF'; bb=d.textbbox((0,0),t,font=f)
    tw=bb[2]-bb[0]; th=bb[3]-bb[1]
    d=ImageDraw.Draw(img)
    d.text(((x0+x1)/2-tw/2-bb[0], y0+h*0.68-th/2-bb[1]), t, font=f, fill=(255,255,255,255))
    return img.resize((size_px,size_px), Image.LANCZOS)
import os
out='D:/PDF reader/branding'
doc_icon(1024).save(f'{out}/icon_1024.png')
for name,px in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    os.makedirs(f'{out}/android/mipmap-{name}',exist_ok=True)
    doc_icon(px).save(f'{out}/android/mipmap-{name}/ic_launcher.png')
os.makedirs(f'{out}/web/icons',exist_ok=True)
doc_icon(32).save(f'{out}/web/favicon.png')
for px in (192,512):
    doc_icon(px).save(f'{out}/web/icons/Icon-{px}.png')
    doc_icon(px,scale=0.62).save(f'{out}/web/icons/Icon-maskable-{px}.png')
ico=doc_icon(256)
ico.save(f'{out}/app_icon.ico', sizes=[(16,16),(24,24),(32,32),(48,48),(64,64),(128,128),(256,256)])
