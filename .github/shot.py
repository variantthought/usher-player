import time,os
from playwright.sync_api import sync_playwright
os.makedirs('shots',exist_ok=True)
FS="()=>[document.fullscreenElement&&document.fullscreenElement.tagName,innerWidth,innerHeight,document.querySelectorAll('iframe').length]"
with sync_playwright() as p:
    b=p.chromium.launch()
    for name,refuse in [('ok',False),('refused',True)]:
        c=b.new_context(viewport={'width':900,'height':420},locale='en-US'); pg=c.new_page()
        pg.on('pageerror',lambda e:print('pageerror',str(e)[:300]))
        if refuse: pg.add_init_script("Element.prototype.requestFullscreen=()=>Promise.reject(new Error('no'))")
        pg.goto('http://localhost:8080/?watch=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DaqzKN-tHQqQ'); time.sleep(15)
        g=pg.get_by_text('Got it')
        if g.count() and g.first.is_visible(): g.first.click()
        pg.evaluate("()=>{const e=document.querySelector('flt-semantics-placeholder')||document.querySelector('flutter-view')?.shadowRoot?.querySelector('flt-semantics-placeholder'); e&&e.click()}"); time.sleep(2)
        labels=lambda:pg.evaluate("()=>[...document.querySelectorAll('flt-semantics')].map(e=>(e.getAttribute('aria-label')||e.innerText||'').trim().slice(0,40)).filter(x=>x)")
        def tap(label):
            l=pg.locator('flt-semantics[role=button]').filter(has_text=label)
            if not l.count(): l=pg.locator(f'flt-semantics[aria-label*="{label}"]')
            if not l.count(): l=pg.locator(f'flt-semantics[title*="{label}"]')
            print(name,'find',label,l.count())
            if l.count():
                l.last.scroll_into_view_if_needed(); x=l.last.bounding_box(); pg.mouse.click(x['x']+x['width']/2,x['y']+x['height']/2)
            time.sleep(3)
        pg.screenshot(path=f'shots/{name}0.png'); print(name,'start',pg.evaluate(FS),labels())
        pg.evaluate("()=>{const f=document.querySelector('iframe'); if(f) f.dataset.mark='1'}")
        tap('Expand player'); pg.screenshot(path=f'shots/{name}1.png'); print(name,'expanded',pg.evaluate(FS),labels())
        print(name,'same iframe',pg.evaluate("()=>document.querySelector('iframe')?.dataset.mark"))
        if not refuse: pg.evaluate("()=>document.exitFullscreen()"); time.sleep(3)
        else: tap('Shrink player')
        pg.screenshot(path=f'shots/{name}2.png'); print(name,'left',pg.evaluate(FS),labels())
        tap('Expand player'); print(name,'again',pg.evaluate(FS),labels())
        c.close()
