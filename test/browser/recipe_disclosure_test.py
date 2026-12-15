"""Native disclosures survive real LiveView patches, including cooking's clock."""
import os
import shutil
from playwright.sync_api import sync_playwright, expect

with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    page = browser.new_page(viewport={'width': 1280, 'height': 1000})
    errors = []
    page.on('pageerror', lambda error: errors.append(str(error)))

    def visit(path):
        page.goto('http://127.0.0.1:4002' + path)
        page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")

    def toggle(panel, opened):
        if panel.evaluate('(el) => el.open') != opened:
            panel.locator(':scope > summary').click()
        expect(panel).to_have_js_property('open', opened)

    def settled():
        page.wait_for_function("!document.querySelector('.phx-change-loading, .phx-click-loading, .phx-submit-loading')")

    def set_all(opened):
        # Open parents first; close children before hiding their summaries.
        panels = page.locator('main details:not(#recipe-dose)').all()
        for panel in panels if opened else reversed(panels):
            toggle(panel, opened)
        settled()

    def check_all(opened):
        for panel in page.locator('main details:not(#recipe-dose)').all():
            expect(panel).to_have_js_property('open', opened)

    page.goto('http://127.0.0.1:4002/admin/recipes')
    page.locator('#admin-pin').fill('654321')
    page.locator('#admin-pin-form button').click()
    page.wait_for_url('**/admin/recipes')
    page.locator('#recipe-search').fill('Disclosure browser recipe')
    row = page.locator('article[id^="recipes-"]').filter(has_text='Disclosure browser recipe').last
    expect(row).to_be_visible()
    recipe_id = row.get_attribute('id').removeprefix('recipes-')
    preview = row.locator('details')
    toggle(preview, True)
    page.mouse.move(0, 0)
    page.locator('#recipe-search').fill('Disclosure browser')
    settled()
    expect(preview).to_have_js_property('open', True)

    visit(f'/admin/recipes/{recipe_id}')
    expect(page.locator('#recipe-calculator')).to_be_visible()
    information = page.get_by_role('dialog', name='O receptu')
    expect(information).not_to_be_visible()
    page.get_by_role('button', name='O receptu').click()
    expect(information).to_be_visible()
    page.keyboard.press('Escape')
    expect(information).not_to_be_visible()
    expect(page.get_by_role('button', name='O receptu')).to_be_focused()
    # Portion changes leave reference material outside the main reading flow.
    for opened, adults in [(False, '11'), (True, '12'), (False, '13')]:
        set_all(opened)
        page.locator('[name="calculator[adults]"]').fill(adults)
        page.locator('[name="calculator[adults]"]').press('Tab')
        settled()
        expect(page.locator('#actual-portions')).to_contain_text(adults)
        check_all(opened)

    visit(f'/admin/recipes/{recipe_id}/edit')
    notes = page.locator('#recipe-form input[name$="[notes]"]').first
    expect(notes).to_be_visible()
    notes.fill('Poznámka zůstává při přepočtu')
    notes.press('Tab')
    settled()
    page.locator('#recipe-form input[name$="[quantity]"]').fill('3')
    page.locator('#recipe-form input[name$="[quantity]"]').press('Tab')
    settled()
    expect(notes).to_be_visible()
    expect(notes).to_have_value('Poznámka zůstává při přepočtu')

    visit(f'/admin/recipes/{recipe_id}/procedure')
    for opened, name in [(True, 'Konvektomat'), (False, 'Sporák')]:
        set_all(opened)
        page.locator('[name="procedure[name]"]').fill(name)
        page.locator('[name="procedure[name]"]').press('Tab')
        settled()
        check_all(opened)
    step = page.locator('[data-procedure-step]').first
    panel = step.locator(':scope > details')
    panel_id = panel.get_attribute('id')
    toggle(panel, True)
    step.locator('[phx-click="move"][phx-value-direction="down"]').click()
    settled()
    expect(page.locator(f'[id="{panel_id}"]')).to_have_js_property('open', True)
    expect(page.locator('[data-procedure-step]').last.locator(':scope > details')).to_have_attribute('id', panel_id)
    # Native selects keep their selection while their surrounding panel stays open.
    page.locator(f'[id="{panel_id}"] select[name$="[phase]"]').select_option('prepare')
    settled()
    expect(page.locator(f'[id="{panel_id}"] select[name$="[phase]"]')).to_have_value('prepare')
    expect(page.locator(f'[id="{panel_id}"]')).to_have_js_property('open', True)

    # Leave unsaved editor changes; start from the saved offline procedure.
    visit(f'/admin/recipes/{recipe_id}/cook')
    page.locator('#start-cooking button[type="submit"]').click()
    page.wait_for_url('**/admin/cooking/*')
    page.locator('[phx-click="step"][phx-value-action="started"]').first.click()
    settled()
    set_all(True)
    # More than two real five-second clock refreshes.
    page.wait_for_timeout(11000)
    check_all(True)
    countdown = page.locator('#cooking-timers [data-cooking-countdown]').first
    before = countdown.get_attribute('data-deadline')
    page.locator('#cooking-timers [phx-value-action="plus"]').first.click()
    expect(countdown).not_to_have_attribute('data-deadline', before)
    check_all(True)
    set_all(False)
    before = countdown.get_attribute('data-deadline')
    timer_options = page.locator('#cooking-timers details').first
    toggle(timer_options, True)
    page.locator('#cooking-timers [phx-value-action="minus"]').first.click()
    expect(countdown).not_to_have_attribute('data-deadline', before)
    expect(timer_options).to_have_js_property('open', True)
    toggle(timer_options, False)
    page.wait_for_timeout(5500)
    check_all(False)
    assert not errors, errors
    browser.close()
print('Recipe disclosures: library, detail, ingredient editor, procedure reorder/selects and live cooking timers passed')
