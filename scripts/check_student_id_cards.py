"""Verify synthetic PDF fixtures only. Uses PyMuPDF and OpenCV."""
from pathlib import Path
import sys
import fitz
import cv2
import numpy as np

MM = 72 / 25.4
W, H = 54 * MM, 85.6 * MM
GX, GY = 10 * MM, 5 * MM
A4W, A4H = 210 * MM, 297 * MM
LEFT, TOP = (A4W - 2*W - GX)/2, (A4H - 3*H - 2*GY)/2

def slot(i, back=False, short=False):
    col, row = i % 2, i // 2
    if back:
        if short:
            row = 2-row
        else:
            col = 1-col
    x, y = LEFT+col*(W+GX), TOP+row*(H+GY)
    return fitz.Rect(x,y,x+W,y+H)

def check_page(page, width, height):
    assert abs(page.rect.width-width)<0.1 and abs(page.rect.height-height)<0.1, page.rect

def raster(page, rect):
    pix=page.get_pixmap(matrix=fitz.Matrix(5,5),clip=rect,alpha=False)
    return np.frombuffer(pix.samples,dtype=np.uint8).reshape(pix.height,pix.width,pix.n)[:,:,:3].copy()

def scan(page, rect, value):
    img=raster(page,rect)
    detector=cv2.QRCodeDetector()
    # Restrict scan to the lower-left QR area, with the printed quiet zone.
    crop=img[int(img.shape[0]*.63):, :int(img.shape[1]*.46)]
    text, _, _=detector.detectAndDecode(crop)
    if not text:
        text, _, _=detector.detectAndDecode(img)
    assert text==value, (text,value,rect)

def check_back(page,rect,value):
    raw=page.get_text(clip=rect)
    assert value in raw, (raw,value,rect)

def check_sheet(path,count,short=False):
    with fitz.open(path) as doc:
        assert len(doc)==((count+5)//6)*2
        for start in range(0,count,6):
            front,back=doc[(start//6)*2],doc[(start//6)*2+1]
            check_page(front,A4W,A4H);check_page(back,A4W,A4H)
            used=min(6,count-start)
            for i in range(used):
                ref=f"ST-2026-{start+i}"
                scan(front,slot(i),"SUFFAH-ID:"+ref)
                check_back(back,slot(i,True,short),ref)
            for i in range(used,6):
                for page,rect in [(front,slot(i)),(back,slot(i,True,short))]:
                    img=raster(page,rect+ (1,1,-1,-1))
                    assert np.mean(img>245)>.995, "Unused slot is not blank"
    print(f"{path.name}: {count} matched cards, decoded QR, blank slots verified")

folder=Path(sys.argv[1])
with fitz.open(folder/"individual.pdf") as doc:
    assert len(doc)==2
    for page in doc:
        check_page(page,W,H)
    scan(doc[0],doc[0].rect,"SUFFAH-ID:ST-2026-0")
    check_back(doc[1],doc[1].rect,"ST-2026-0")
check_sheet(folder/"a4-long.pdf",7)
check_sheet(folder/"a4-short.pdf",3,True)
