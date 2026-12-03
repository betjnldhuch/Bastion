"""Original printed plates and public noticeboards for square and strip UVs."""
from PIL import Image, ImageDraw, ImageFont
import numpy as np

KEYS = ('aptsforrent_lae2', 'notice01_128', 'fire_exit128', 'ambulanceparking_64',
        'cop_notice', 'parkingsign01_128', 'exit_noexit128', 'notice02')

def draw_placard(key, w, h):
    ink = '#24343b'
    cream = '#f4ecd5'
    blue = '#315d70'
    red = '#a14032'
    green = '#25624f'
    im = Image.new('RGB', (w,h), cream)
    pen = ImageDraw.Draw(im)
    rng = np.random.default_rng(4700 + KEYS.index(key))
    def box(x, y, right, bottom, fill):
        pen.rectangle((int(x*w), int(y*h), int(right*w)-1, int(bottom*h)-1), fill)
    def label(y, text, size, color, span=.87):
        px = max(6,int(size*h))
        font = ImageFont.load_default(size=px)
        while pen.textlength(text,font=font)>span*w and px>6:
            px -= 1
            font = ImageFont.load_default(size=px)
        pen.text((w*.5,h*y),text,fill=color,font=font,anchor='mm',stroke_width=int(px>=62),stroke_fill=color)
    if key == 'aptsforrent_lae2':
        box(0,0,1,.19,blue); label(.095,'HARBOR COURT',.11,cream)
        label(.37,'APARTMENTS',.175,ink); label(.55,'FOR RENT',.175,ink)
        box(.09,.68,.91,.69,blue); label(.77,'LEASING OFFICE',.088,ink)
        label(.91,'555 0142',.115,blue)
    elif key == 'notice01_128':
        box(.035,.035,.965,.965,blue); box(.048,.048,.952,.952,cream)
        box(.08,.10,.92,.37,blue); label(.23,'NOTICE',.21,cream)
        label(.53,'CAMERAS',.16,ink); label(.7,'IN USE',.165,ink)
        label(.875,'BUILDING SERVICES',.06,blue)
    elif key == 'fire_exit128':
        box(0,0,1,1,green); box(.07,.075,.93,.087,cream)
        label(.28,'FIRE',.26,cream); label(.53,'EXIT',.27,cream)
        box(.13,.71,.87,.725,cream); label(.85,'KEEP CLEAR',.12,cream)
    elif key == 'ambulanceparking_64':
        box(.035,.035,.965,.965,red); box(.055,.055,.945,.945,cream)
        label(.24,'AMBULANCE',.15,red); label(.42,'BAY',.21,ink)
        box(.10,.58,.90,.79,red); label(.685,'KEEP CLEAR',.115,cream)
        label(.875,'24 HOURS',.075,ink)
    elif key == 'cop_notice':
        box(0,0,1,1,'#876647')
        for bx,by in ((.025,.025),(.51,.025),(.025,.51),(.51,.51)):
            box(bx,by,bx+.46,by+.46,'#a78154')
            for j in range(9):
                x=bx+.015+(j%3)*.14+rng.uniform(0,.03)
                y=by+.025+(j//3)*.13+rng.uniform(0,.022)
                sheet=rng.choice(['#eee4cb','#e0d0b5','#c8d7cb','#dfb8a1'])
                box(x,y,x+.12,y+.135,sheet)
                box(x+.01,y+.025,x+.105,y+.04,blue)
                for line in range(3):
                    top=y+.06+.019*line
                    box(x+.012,top,x+rng.uniform(.07,.11),top+.004,ink)
                pen.ellipse((int((x+.055)*w),int((y+.004)*h),int((x+.064)*w),int((y+.012)*h)),fill=red)
    elif key == 'parkingsign01_128':
        box(0,0,1,1,blue); box(.02,.06,.98,.94,cream)
        font = ImageFont.load_default(size=int(.66*h))
        pen.text((.42*w,.49*h),'PARKING',font=font,fill=blue,anchor='mm')
        points = ((.81,.20),(.85,.20),(.85,.49),(.90,.49),(.83,.80),(.76,.49),(.81,.49))
        pen.polygon([(int(x*w),int(y*h)) for x,y in points],fill=blue)
    elif key == 'exit_noexit128':
        box(0,0,1,.165,ink); label(.08,'CLEARANCE  4 m',.098,cream)
        box(.025,.19,.975,.54,green); label(.36,'EXIT',.25,cream)
        box(.025,.58,.975,.98,red); label(.77,'NO EXIT',.22,cream)
    else:
        box(.035,.035,.965,.965,ink); box(.052,.052,.948,.948,cream)
        box(.08,.095,.92,.35,red); label(.215,'PRIVATE',.18,cream)
        label(.52,'PROPERTY',.175,ink); box(.14,.68,.86,.69,red)
        label(.795,'NO TRESPASSING',.09,ink)
    grain = rng.normal(0,2.4,(h,w,1))
    return Image.fromarray(np.clip(np.asarray(im)+grain,0,255).astype('uint8'))
