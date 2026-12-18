// node desktop.cjs path/to/packaged/ui/index.html [preview-directory]
const {chromium} = require('playwright');
const assert = require('node:assert/strict');
const path = require('node:path');
const {pathToFileURL} = require('node:url');
(async () => {
  const browser = await chromium.launch({channel:'msedge',headless:true});
  try {
    const page = await browser.newPage({viewport:{width:1280,height:720}});
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.addInitScript(() => {
      window.calls = [];
      window.BastionNative = {
        platform:'pc', respond(){throw new Error('RPC from local menu')},
        local(...args){calls.push(args)}
      };
    });
    await page.goto(pathToFileURL(path.resolve(process.argv[2])).href);
    assert.deepEqual(errors,[]);
    const snap = async name => {
      if (process.argv[3]) await page.screenshot({path:path.join(process.argv[3],name+'.png')});
    };
    await page.evaluate(() => BastionDesk.init(100,true));
    await snap('arrival');
    await page.evaluate(() => {
      BastionDesk.loaded();
      BastionUI.hud({id:42,lvl:12,hp:92,arm:48,food:83,cash:45000,bank:105000});
      BastionUI.weapon(24,7,30);
      BastionDesk.status(1183,3);
      BastionDesk.open('1 100 100'+' 0'.repeat(14),[87,83,65,68,70,1046,32,67,65,68,87,83,72,32],true,2,true);
      BastionDesk.locate(1500,-1200);
      return document.querySelector('#b-world img').decode();
    });
    assert.equal(await page.locator('#b-me').evaluate(e => e.style.left), '75%');
    assert(await page.evaluate(() => BastionMapPoints.length > 300 && BastionMapPoints.some(p => p[3].includes('КПП'))));
    assert(await page.locator('#b-points img').count() > 25);
    await page.evaluate(() => Promise.all(Array.from(document.querySelectorAll('#b-points img'), img => img.decode())));
    assert(await page.evaluate(() => !document.dispatchEvent(new MouseEvent('contextmenu',{cancelable:true}))));
    await page.click('#b-pois');
    assert(!await page.locator('#b-points').isVisible());
    await page.click('#b-pois');
    const r = await page.locator('#b-world').boundingBox();
    await page.mouse.click(711,321,{button:'right'});
    assert.deepEqual(await page.evaluate(() => calls.at(-1)),[5,Math.round((711-r.x)*6000/r.width-3000),String(Math.round(3000-(321-r.y)*6000/r.height))]);
    for (const [id,img] of [['me','player'],['pin','waypoint']]) {
      assert((await page.locator('#b-'+id).evaluate(e => getComputedStyle(e).backgroundImage)).includes('/icons/'+img+'.png'));
    }
    assert.match(await page.locator('#b-distance').textContent(),/м$/);
    await page.click('#b-in');
    await snap('map');
    await page.evaluate(() => {
      BastionUI.hud({id:42,lvl:12,hp:92,arm:48,food:83,cash:45000,bank:105000,minutes:65,scope:1});
      BastionUI.weapon(34,1,7);
    });
    assert.equal(await page.textContent('#h-clock'),'01:05');
    assert(await page.locator('svg[viewBox="-200 -200 400 400"]').isVisible());
    await page.evaluate(() => BastionUI.weapon(0,0,0));
    assert(!await page.locator('svg[viewBox="-200 -200 400 400"]').isVisible());
    await page.locator('#h-wimg').evaluate(img=>img.decode());
    await page.click('[data-tab=mods]');
    assert(await page.locator('#b-empty').isVisible());
    assert(!await page.locator('#b-hand').isVisible());
    await page.click('[data-tab=interface]');
    await page.click('#b-hand');
    assert(!await page.locator('#h-wimg').isVisible());
    await page.click('#b-hand');
    await page.click('[data-tab=audio]');
    await page.locator('#b-effects').press('ArrowLeft');
    assert.equal(await page.inputValue('#b-effects'),'99');
    await snap('audio');
    await page.click('#b-volume');
    assert.equal(await page.evaluate(() => calls.at(-1)[0]),4);
    await page.click('#b-quit');
    assert.equal(await page.evaluate(() => calls.at(-1)[0]),4);
    await page.click('#b-quit');
    assert.equal(await page.evaluate(() => calls.at(-1)[0]),3);
    await page.click('[data-tab=video]');
    await page.click('[data-quality="2"]');
    await page.locator('#b-sharpness').press('ArrowRight');
    await snap('video');
    await page.click('[data-tab=keys]');
    await page.click('[aria-label="Вперёд"]');
    await page.keyboard.press('s');
    assert.match(await page.locator('#b-msg').textContent(),/занята/);
    await page.keyboard.press('k');
    await page.click('#b-apply');
    const pending = await page.evaluate(() => calls.at(-1));
    assert.deepEqual(pending,[2,0,'2 100 100 75'+' 0'.repeat(13)+' 100 99 100 100 100 100 56']);
    await page.evaluate(() => BastionDesk.saved(true));
    await snap('controls');
    for (const [width,height] of [[640,480],[1920,1080],[1024,768]]) {
      await page.setViewportSize({width,height});
      assert(await page.evaluate(() => ['#b-pause','header','footer','#b-keys'].every(s => {
        const node = document.querySelector('#b-pause '+s) || document.querySelector(s);
        return node.scrollWidth <= node.clientWidth;
      })), 'layout overflow at '+width);
    }
    await page.keyboard.press('Escape');
    assert.equal(await page.evaluate(() => calls.at(-1)[0]),1);
    await page.evaluate(() => BastionDesk.close());
    await snap('hud');
    assert.deepEqual(errors,[]);
    console.log('PASS desktop loading, map, local IPC, bindings, graphics, HUD and layout');
  } finally { await browser.close(); }
})().catch(err=>{console.error(err); process.exitCode=1;});
