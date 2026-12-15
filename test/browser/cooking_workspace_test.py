"""Real LiveView acceptance: serving, controls, return and explicit improvement.

Uses the isolated MIX_ENV=test server in scroll_server.exs. No real cooking,
external requests or production records. Run with COZY_SCROLL_BROWSER=chromium.
"""
import os
import shutil
import time
from playwright.sync_api import sync_playwright, expect

BASE = 'http://127.0.0.1:4002'
advice = f'Vývar přilévat na dvakrát. (ověření {time.time_ns()})'
with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    page = browser.new_page(viewport={'width': 390, 'height': 844})
    errors = []
    page.on('pageerror', lambda error: errors.append(str(error)))

    def settled():
        page.wait_for_function("!document.querySelector('.phx-change-loading, .phx-click-loading, .phx-submit-loading')")

    def visit(path):
        page.goto(BASE + path)
        page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")

    def check_button_contrast():
        # Theme changes must preserve readable primary and secondary actions.
        for theme in ['light', 'noir']:
            page.evaluate('(theme) => document.documentElement.dataset.theme = theme', theme)
            failures = page.evaluate("""() => {
                const buttons = [...document.querySelectorAll('.recipe-workspace .btn:not(:disabled)')].filter(button => button.checkVisibility());
                const canvas = document.createElement('canvas');
                canvas.width = canvas.height = 1;
                const ctx = canvas.getContext('2d', {willReadFrequently: true});
                const luminance = color => {
                    ctx.clearRect(0, 0, 1, 1);
                    ctx.fillStyle = color;
                    ctx.fillRect(0, 0, 1, 1);
                    const rgb = [...ctx.getImageData(0, 0, 1, 1).data].slice(0, 3).map(v => {
                        v /= 255;
                        return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
                    });
                    return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
                };
                return buttons.flatMap(button => {
                    const style = getComputedStyle(button);
                    const fg = luminance(style.color), bg = luminance(style.backgroundColor);
                    const ratio = (Math.max(fg, bg) + 0.05) / (Math.min(fg, bg) + 0.05);
                    return ratio < 4.5 ? [{text: button.textContent.trim(), ratio, color: style.color, background: style.backgroundColor}] : [];
                });
            }""")
            assert not failures, (theme, failures)
        page.evaluate("document.documentElement.dataset.theme = 'light'")

    page.goto(BASE + '/admin/recipes')
    page.locator('#admin-pin').fill('654321')
    page.locator('#admin-pin-form button').click()
    page.wait_for_url('**/admin/recipes')
    page.locator('#recipe-search').fill('Cooking workspace browser fixture')
    page.wait_for_function("[...document.querySelectorAll('article[id^=recipes-]')].every(row => row.textContent.includes('Cooking workspace browser fixture'))")
    row = page.locator('article[id^="recipes-"]').filter(has_text='Cooking workspace browser fixture').last
    recipe_id = row.get_attribute('id').removeprefix('recipes-')
    check_button_contrast()
    visit(f'/admin/recipes/{recipe_id}/procedure')
    page.get_by_role('button', name='Použít tuto metodu jako výchozí').click()
    settled()
    expect(page.locator('[role="alert"]:visible')).to_have_count(0)
    page.locator('#procedure-editor input[name$="[title]"]').first.fill('Neuložený pokyn')
    expect(page.locator('#procedure-editor')).to_have_attribute('data-dirty', 'true')
    page.once('dialog', lambda dialog: dialog.dismiss())
    page.locator(f'a[href="/admin/recipes/{recipe_id}"]').click()
    expect(page).to_have_url(BASE + f'/admin/recipes/{recipe_id}/procedure')
    expect(page.locator('#procedure-editor input[name$="[title]"]').first).to_have_value('Neuložený pokyn')
    page.get_by_role('button', name='Zahodit neuložené změny').click()
    expect(page.locator('#procedure-editor')).to_have_attribute('data-dirty', 'false')
    visit(f'/admin/recipes/{recipe_id}/cook')
    page.locator('#start-cooking button[type="submit"]').click()
    page.wait_for_url('**/admin/cooking/*')
    session_path = page.url.removeprefix(BASE)
    check_button_contrast()
    expect(page.get_by_text('Připojeno', exact=True)).to_be_visible()
    expect(page.get_by_text('Spojení přerušeno.', exact=False)).not_to_be_visible()
    expect(page.locator('article[id^="cooking-step-"]')).to_have_count(1)
    expect(page.locator('article[id^="cooking-step-"] > h2')).to_contain_text('Trouba')
    initial_amount = page.locator('article[id^="cooking-step-"] .font-medium p').first.inner_text()
    norm_value, expected_amount = ('1.5', '750 g') if '1 kg' in initial_amount else ('2', '1 kg')
    page.locator('article[id^="cooking-step-"] [phx-value-action="started"]').click()
    settled()
    expect(page.locator('article[id^="cooking-step-"] > h2')).to_contain_text('Příloha')
    page.locator('article[id^="cooking-step-"] [phx-value-action="started"]').click()
    settled()
    expect(page.locator('#cooking-timers [data-cooking-countdown]')).to_have_count(2)
    deadlines = page.locator('#cooking-timers [data-cooking-countdown]').evaluate_all('(els) => els.map(el => el.dataset.deadline)')

    page.locator('[phx-click="overview"]').click()
    blocked = page.locator('article[id^="cooking-step-"]').filter(has_text='Dokončení po troubě')
    expect(blocked.locator('[phx-value-action="done"]')).to_be_disabled()
    expect(blocked).to_contain_text('Čeká na:')
    expect(blocked).to_contain_text('Trouba')
    page.locator('[phx-click="overview"]').click()
    settled()

    # Clock patches and overdue controls must not move the card or erase a draft.
    card_title = page.locator('article[id^="cooking-step-"] > h2').inner_text()
    page.locator('article[id^="cooking-step-"] .cooking-note-entry button').click()
    page.locator('article[id^="cooking-step-"] textarea[name="note[text]"]').fill('Přilévat na dvakrát.')
    page.wait_for_timeout(6000)
    expect(page.locator('article[id^="cooking-step-"] > h2')).to_have_text(card_title)
    expect(page.locator('article[id^="cooking-step-"] textarea[name="note[text]"]')).to_have_value('Přilévat na dvakrát.')
    page.evaluate('window.liveSocket.disconnect()')
    expect(page.get_by_text('Spojení přerušeno.', exact=False)).to_be_visible()
    page.evaluate('window.liveSocket.connect()')
    page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
    expect(page.get_by_text('Připojeno', exact=True)).to_be_visible()
    expect(page.locator('article[id^="cooking-step-"] textarea[name="note[text]"]')).to_have_value('Přilévat na dvakrát.')

    expect(page.locator('#cooking-timers').get_by_role('button', name='Zkontrolovat', exact=True)).to_have_count(2)
    expect(page.locator('article[id^="cooking-step-"] [phx-value-action="done"]')).to_be_enabled()

    for width, height in [(360, 800), (390, 844), (768, 1024), (1024, 768)]:
        page.set_viewport_size({'width': width, 'height': height})
        assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), f'overflow at {width}'
    page.set_viewport_size({'width': 390, 'height': 844})
    # 200% text expansion is separate from changing the device scale factor.
    page.evaluate("document.documentElement.style.fontSize = '200%'")
    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), page.evaluate('Array.from(document.querySelectorAll("body *")).filter(el => el.getBoundingClientRect().right > innerWidth && el.getBoundingClientRect().width > 0).slice(-12).map(el => [el.tagName, el.id, el.className, el.textContent.slice(0,80)])')
    page.evaluate("document.documentElement.style.fontSize = ''")

    proposal = page.locator('article[id^="cooking-step-"] section[id^="proposal-step-"]')
    expect(proposal).to_be_visible()
    page.locator('article[id^="cooking-step-"] select[name="note[field]"]').select_option('tip')
    page.locator('article[id^="cooking-step-"] input[name="note[value]"]').fill(advice)
    page.locator('article[id^="cooking-step-"] button', has_text='Uložit poznámku a návrh').click()
    settled()
    improvements = page.locator('#cooking-improvements')
    page.keyboard.press('Escape')
    page.locator('#open-cooking-tools').click()
    expect(improvements).to_be_visible()
    expect(improvements).to_contain_text(advice)
    improvements.locator('input[type="checkbox"]').check()
    improvements.get_by_role('button', name='Uložit vybrané změny do receptu').click()
    expect(improvements).to_contain_text('Uloženo do receptu')
    # Its original snapshot must still show the old instruction/advice.
    expect(page.locator('article[id^="cooking-step-"]')).not_to_contain_text(advice)

    visit(f'/admin/recipes/{recipe_id}')
    visit(session_path)
    assert page.locator('#cooking-timers [data-cooking-countdown]').evaluate_all('(els) => els.map(el => el.dataset.deadline)') == deadlines
    expect(page.locator('#cooking-timers')).to_contain_text('Kontrola')
    page.screenshot(path='/tmp/cooking-workspace-mobile.png', full_page=True)
    page.set_viewport_size({'width': 1024, 'height': 768})
    page.screenshot(path='/tmp/cooking-workspace-tablet.png', full_page=True)

    visit(f'/admin/recipes/{recipe_id}/cook')
    page.locator('#start-cooking button[type="submit"]').click()
    page.wait_for_url('**/admin/cooking/*')
    expect(page.locator('article[id^="cooking-step-"]')).to_contain_text(advice)
    # A norm proposal is expressed for the source dose, never for this batch.
    page.locator('article[id^="cooking-step-"] .cooking-note-entry button').click()
    page.locator('article[id^="cooking-step-"] textarea[name="note[text]"]').fill('Pro základní dávku stačí méně.')
    expect(page.locator('article[id^="cooking-step-"] select[name="note[field]"]')).to_be_visible()
    page.locator('article[id^="cooking-step-"] select[name="note[field]"]').select_option('quantity')
    page.locator('article[id^="cooking-step-"] input[name="note[value]"]').fill(norm_value)
    expect(page.locator('article[id^="cooking-step-"] input[name="note[line_id]"]')).to_be_visible()
    page.locator('article[id^="cooking-step-"] input[name="note[line_id]"]').check()
    page.locator('article[id^="cooking-step-"] button', has_text='Uložit poznámku a návrh').click()
    settled()
    page.keyboard.press('Escape')
    page.locator('#open-cooking-tools').click()
    page.locator('#cooking-improvements input[type="checkbox"]').check()
    page.locator('#cooking-improvements').get_by_role('button', name='Uložit vybrané změny do receptu').click()
    expect(page.locator('#cooking-improvements')).to_contain_text('Uloženo do receptu')
    expect(page.locator('article[id^="cooking-step-"] .font-medium p').first).to_have_text(initial_amount)
    visit(f'/admin/recipes/{recipe_id}/cook')
    page.locator('#start-cooking button[type="submit"]').click()
    page.wait_for_url('**/admin/cooking/*')
    expect(page.locator('article[id^="cooking-step-"]')).to_contain_text(expected_amount)
    assert not errors, errors
    browser.close()
print('Cooking workspace: mobile/tablet, 200% text, concurrent controls, blocked step, preserved draft, return, explicit improvement and next cooking passed')
