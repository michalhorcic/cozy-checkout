"""Verify actual server PDFs, two-column page geometry and the live opener.

PDF viewers/native print dialogs are not automated in headless WebKit. All layout
assertions below inspect the real PDF pages rather than emulated HTML print media.
"""
import os
import re
import shutil
from urllib.parse import urlencode
from pathlib import Path
import fitz
from playwright.sync_api import sync_playwright, expect

base_url = 'http://127.0.0.1:4002'
style_signature = """() => {
  const layout = getComputedStyle(document.querySelector('#food-layout'));
  const row = getComputedStyle(document.querySelector('.shopping-item-summary'));
  return {
    theme: document.documentElement.dataset.theme,
    background: layout.backgroundColor,
    color: layout.color,
    display: row.display,
    fonts: row.fontFamily,
    stylesheets: [...document.querySelectorAll('link[rel=stylesheet]')].map(link => link.href)
  };
}"""

with sync_playwright() as p:
    engine = os.environ.get('COZY_SCROLL_BROWSER', 'webkit')
    options = {}
    if engine == 'chromium' and shutil.which('chromium'):
        options = {'executable_path': shutil.which('chromium'), 'args': ['--no-sandbox']}
    browser = getattr(p, engine).launch(**options)
    for theme in ['noir', 'light']:
        context = browser.new_context(viewport={'width': 1280, 'height': 800})
        context.add_init_script(f"localStorage.setItem('cozy-design', '{theme}')")
        page = context.new_page()
        errors = []
        context.on('page', lambda opened: opened.on('pageerror', lambda error: errors.append(str(error))))
        page.on('pageerror', lambda error: errors.append(str(error)))
        page.goto(base_url + '/admin/login')
        page.locator('#admin-pin').fill('654321')
        page.locator('#admin-pin-form button').click()
        page.wait_for_url('**/admin')
        page.goto(base_url + '/admin/kitchen-shopping?from=2027-01-08&to=2027-01-10')
        page.wait_for_function("document.querySelector('[data-phx-main]').classList.contains('phx-connected')")
        page.locator('#shopping-selection > summary').click()
        long_group = page.locator('[name="range[booking]"] option').filter(has_text='Safari long PDF booking').last.get_attribute('value')
        group = page.locator('[name="range[booking]"] option').filter(has_text='Safari print booking').last
        page.locator('[name="range[booking]"]').select_option(group.get_attribute('value'))
        page.locator('#generate-shopping-list').click()
        expect(page.locator('[data-shopping-check]')).to_have_count(2)
        page.locator('[name="filter[search]"]').fill('Safari print')
        page.locator('[name="filter[mode]"]').select_option('Sezona')
        expect(page.locator('#print-filtered-shopping-list')).to_have_attribute('href', re.compile('mode=Sezona'))
        salt = page.locator('[data-shopping-row]').filter(has_text='Safari print salt')
        # Search still has focus: WebKit emits another identical filter change
        # on mousedown. It must not replace the checkbox before mouseup/click.
        salt.locator('[data-shopping-check]').check()
        expect(salt.locator('[data-shopping-check]')).to_be_checked()
        expect(page.locator('#shopping-checked-count')).to_have_text('1')
        original_styles = page.evaluate(style_signature)
        assert original_styles['theme'] == theme

        for link_id, count in [('print-shopping-list', 2), ('print-filtered-shopping-list', 2), ('print-unchecked-shopping-list', 1)]:
            link = page.locator('#' + link_id)
            expect(link).to_have_attribute('target', '_blank')
            expect(link).to_have_attribute('rel', 'noopener')
            pdf_url = link.get_attribute('href')
            assert '/admin/kitchen-shopping/pdf?' in pdf_url
            response = context.request.get(pdf_url)
            assert response.status == 200, response.text()
            assert response.headers['content-type'].startswith('application/pdf')
            assert response.headers['content-disposition'].startswith('inline;')
            data = response.body()
            assert data.startswith(b'%PDF-')
            document = fitz.open(stream=data, filetype='pdf')
            assert len(document) == 1
            pdf_page = document[0]
            text = pdf_page.get_text()
            assert text.count('Safari print flour') == 1
            assert text.count('Safari print salt') == count - 1
            words = [word for word in pdf_page.get_text('words') if word[4] in ['flour', 'salt']]
            assert len(words) == count
            if count == 2:
                assert min(word[0] for word in words) < pdf_page.rect.width / 2
                assert max(word[0] for word in words) > pdf_page.rect.width / 2
                assert abs(words[0][1] - words[1][1]) < 2, words
            assert page.evaluate(style_signature) == original_styles
            expect(salt.locator('[data-shopping-check]')).to_be_checked()

        # Real multi-page output: no missing/duplicated rows, both columns on
        # each A4 page, compact page count, no boxes clipped by page margins.
        response = context.request.get(base_url + '/admin/kitchen-shopping/pdf?' + urlencode({
            'from': '2027-01-08', 'to': '2027-01-10', 'booking': long_group
        }))
        assert response.status == 200
        document = fitz.open(stream=response.body(), filetype='pdf')
        assert 2 <= len(document) <= 3, len(document)
        codes = []
        for pdf_page in document:
            assert abs(pdf_page.rect.width - 595.28) < 1
            assert abs(pdf_page.rect.height - 841.89) < 1
            items = [word for word in pdf_page.get_text('words') if word[4].startswith('PDFitem')]
            assert items
            assert min(word[0] for word in items) < pdf_page.rect.width / 2
            assert max(word[0] for word in items) > pdf_page.rect.width / 2
            for word in pdf_page.get_text('words'):
                assert word[0] >= 27 and word[2] <= pdf_page.rect.width - 27, word
                assert word[1] >= 27 and word[3] <= pdf_page.rect.height - 27, word
            codes.extend(word[4] for word in items)
        assert sorted(codes) == [f'PDFitem{i:03}' for i in range(1, 101)], codes
        if os.environ.get('COZY_PDF_ARTIFACT_DIR'):
            artifacts = Path(os.environ['COZY_PDF_ARTIFACT_DIR'])
            artifacts.mkdir(parents=True, exist_ok=True)
            (artifacts / f'shopping-{theme}.pdf').write_bytes(response.body())
            document[0].get_pixmap(matrix=fitz.Matrix(1.5, 1.5)).save(artifacts / f'shopping-{theme}.png')
        assert page.evaluate(style_signature) == original_styles
        expect(salt.locator('[data-shopping-check]')).to_be_checked()
        flour = page.locator('[data-shopping-row]').filter(has_text='Safari print flour')
        flour.locator('[data-shopping-check]').check()
        expect(page.locator('#shopping-checked-count')).to_have_text('2')
        response = context.request.get(page.locator('#print-unchecked-shopping-list').get_attribute('href'))
        assert response.status == 200
        empty_pdf = fitz.open(stream=response.body(), filetype='pdf')
        assert len(empty_pdf) == 1
        empty_text = empty_pdf[0].get_text()
        assert 'Žádná surovina k nákupu' in empty_text
        assert 'Safari print flour' not in empty_text and 'Safari print salt' not in empty_text
        assert not errors, errors
        context.close()
    browser.close()
print('Shopping PDF: all variants, real two-column A4 geometry, 100 rows across pages, no clipping/duplicates and unchanged opener in both themes passed')
