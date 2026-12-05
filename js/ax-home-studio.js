/* Landing-only enhancements. Reuses production authentication and FAQ handlers. */
(function () {
  'use strict';
  const root = document.getElementById('screen-landing');
  if (!root) return;
  const $ = selector => root.querySelector(selector);
  const $$ = selector => Array.from(root.querySelectorAll(selector));
  const menu = $('#ax-home-menu');
  const nav = $('#ax-home-navigation');

  function setMenu(open, restoreFocus) {
    if (!menu || !nav) return;
    nav.classList.toggle('ax-home-menu-open', open);
    menu.setAttribute('aria-expanded', String(open));
    menu.setAttribute('aria-label', open ? 'Close navigation' : 'Open navigation');
    if (restoreFocus) menu.focus();
  }
  if (menu && nav) {
    menu.addEventListener('click', () => setMenu(menu.getAttribute('aria-expanded') !== 'true'));
    nav.addEventListener('click', event => {
      if (event.target.closest('a')) setMenu(false);
    });
    document.addEventListener('click', event => {
      if (menu.getAttribute('aria-expanded') === 'true' && !nav.contains(event.target) && !menu.contains(event.target)) setMenu(false);
    });
    document.addEventListener('keydown', event => {
      if (event.key === 'Escape' && menu.getAttribute('aria-expanded') === 'true') setMenu(false, true);
    });
    window.addEventListener('resize', () => {
      if (window.innerWidth > 900) setMenu(false);
    });
  }

  function bindSwitch(buttonAttribute, viewAttribute, callback) {
    const buttons = $$('[' + buttonAttribute + ']');
    const views = $$('[' + viewAttribute + ']');
    buttons.forEach(button => button.addEventListener('click', () => {
      const selection = button.getAttribute(buttonAttribute);
      buttons.forEach(item => item.setAttribute('aria-pressed', String(item.getAttribute(buttonAttribute) === selection)));
      views.forEach(view => { view.hidden = view.getAttribute(viewAttribute) !== selection; });
      if (callback) callback(selection);
    }));
  }
  bindSwitch('data-home-role', 'data-home-view', role => {
    const caption = $('#ax-home-caption');
    if (caption) caption.textContent = role === 'creator' ? 'Manage projects, editors and deliveries' : 'Discover projects, manage work and track earnings';
  });
  bindSwitch('data-home-flow', 'data-home-flow-view');

  $$('.role-card[role="button"]').forEach(card => {
    card.addEventListener('keydown', event => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault();
        card.click();
      }
    });
  });

  const dialog = $('#ax-home-preview-dialog');
  const expand = $('#ax-home-expand');
  const close = $('#ax-home-dialog-close');
  const content = $('#ax-home-dialog-content');
  if (dialog && expand && close && content && typeof dialog.showModal === 'function') {
    expand.addEventListener('click', () => {
      const active = $('.ax-home-demo-screen [data-home-view]:not([hidden])');
      if (!active) return;
      content.replaceChildren(active.cloneNode(true));
      if (!dialog.open) dialog.showModal();
      close.focus();
    });
    close.addEventListener('click', () => dialog.close());
    dialog.addEventListener('click', event => {
      if (event.target === dialog) {
        const bounds = dialog.getBoundingClientRect();
        if (event.clientX < bounds.left || event.clientX > bounds.right || event.clientY < bounds.top || event.clientY > bounds.bottom) dialog.close();
      }
    });
    dialog.addEventListener('close', () => { content.replaceChildren(); expand.focus(); });
  } else if (expand) {
    expand.hidden = true;
  }

  const input = $('#ax-home-faq-query');
  const count = $('#ax-home-faq-count');
  const rail = $('#faq-cats');
  const items = $$('#faq-list .faq-item');
  if (input && count && rail && items.length) {
    function closeAnswer(item) {
      item.classList.remove('open');
      const answer = item.querySelector('.faq-a');
      const question = item.querySelector('.faq-q');
      if (answer) answer.style.maxHeight = '';
      if (question) question.setAttribute('aria-expanded', 'false');
    }
    function filter() {
      const query = input.value.trim().toLocaleLowerCase();
      const active = rail.querySelector('.faq-cat.active') || rail.querySelector('.faq-cat');
      const category = active && active.getAttribute('data-cat');
      const words = query.split(/\s+/).filter(Boolean);
      let shown = 0;
      items.forEach(item => {
        const matches = words.length ? words.every(word => item.textContent.toLocaleLowerCase().includes(word)) : item.getAttribute('data-cat') === category;
        item.style.display = matches ? '' : 'none';
        if (matches) shown += 1;
        else closeAnswer(item);
      });
      count.textContent = query ? (shown ? shown + (shown === 1 ? ' matching question' : ' matching questions') : 'No matching questions. Try another search.') : '';
    }
    input.addEventListener('input', filter);
    // Clear search before the existing category controller applies its own filter.
    rail.addEventListener('click', event => {
      if (!event.target.closest('.faq-cat')) return;
      input.value = '';
      count.textContent = '';
    }, true);
  }
})();
