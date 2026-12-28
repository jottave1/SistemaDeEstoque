(() => {
  const ITEMS_KEY = 'uniforme-estoque-itens-v1';
  const MOVEMENTS_KEY = 'uniforme-estoque-movimentacoes-v1';
  const THEME_KEY = 'uniforme-tema-v1';
  const currentCategories = [
    'Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva',
    'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo',
    'Protetor lombar', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente',
  ];
  const legacyCategories = ['Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas'];
  const categories = [...currentCategories, ...legacyCategories];
  const categoryNames = {
    Camisas: 'Camisas (tipo antigo)',
    Botas: 'Botas (tipo não especificado)',
    Capacetes: 'Capacetes (tipo não especificado)',
    Óculos: 'Óculos (tipo não especificado)',
    Luvas: 'Luvas (cor não especificada)',
  };
  const apparelSizes = ['P', 'M', 'G', 'GG', 'XG', 'EXG'];
  const bootSizes = Array.from({ length: 15 }, (_, index) => String(index + 34));
  const helmetSizes = ['54', '56', '58', '60', '62', '64'];
  const categorySizes = {
    'Camiseta curta': apparelSizes,
    'Camiseta longa': apparelSizes,
    'Calças': apparelSizes,
    'Luva branca': ['P', 'M', 'G', 'GG', 'XG'],
    'Luva colorida': ['P', 'M', 'G', 'GG', 'XG'],
    'Capa de chuva': ['P', 'M', 'G', 'GG', 'XG'],
    'Botas PVC': bootSizes,
    'Botas comuns': bootSizes,
    'Capacete branco': helmetSizes,
    'Capacete amarelo': helmetSizes,
    'Capacete branco completo': helmetSizes,
    'Protetor lombar': ['P', 'M', 'G', 'GG', 'XG'],
    'Protetor facial': [],
    'Cinturão paraquedista': [],
    'Protetor ocular': [],
    'Óculos de grau': [],
    'Óculos escuro': [],
    'Óculos transparente': [],
    Camisas: ['P', 'M', 'G', 'GG'],
    Botas: bootSizes,
    Capacetes: helmetSizes,
    Óculos: [],
    Luvas: ['P', 'M', 'G', 'GG', 'XG'],
  };
  const customSizeValue = '__outro_tamanho__';
  const $ = (selector) => document.querySelector(selector);
  const body = $('#inventory-body');
  const catalogBody = $('#catalog-body');
  const historyBody = $('#history-balance-body');
  const movementHistoryBody = $('#history-movement-body');
  const itemModal = $('#modal-backdrop');
  const movementModal = $('#movement-backdrop');
  const itemForm = $('#item-form');
  const movementForm = $('#movement-form');
  const toast = $('#toast');
  const categoryOptions = currentCategories.map((category) => `<option value="${escapeHtml(category)}">${escapeHtml(categoryNames[category] || category)}</option>`).join('');
  $('#catalog-category').insertAdjacentHTML('beforeend', categoryOptions);
  $('#movement-category-filter').insertAdjacentHTML('beforeend', categoryOptions);
  const supabaseConfig = window.GRUPO_REAL_SUPABASE || {};
  const supabaseLibrary = window.supabase;
  const supabaseClient = supabaseLibrary?.createClient && supabaseConfig.url && supabaseConfig.publishableKey
    ? supabaseLibrary.createClient(supabaseConfig.url, supabaseConfig.publishableKey, {
      auth: { autoRefreshToken: true, persistSession: true, detectSessionInUrl: true },
    })
    : null;
  const legacyItems = readArray(ITEMS_KEY);
  const legacyMovements = readArray(MOVEMENTS_KEY);
  let inventoryScope = 'real';
  let inventoryEpoch = 0;
  let switchingInventory = false;
  let currentView = 'dashboard';
  let items = [];
  let movements = [];
  let purchaseDocuments = [];
  let movementType = 'saida';
  let movementPending = false;
  let suppliers = [];
  let categoryRecords = [];
  let dataRevision = -1;
  let connectedToServer = false;
  let toastTimer;
  let theme = 'light';
  try { theme = localStorage.getItem(THEME_KEY) === 'dark' ? 'dark' : 'light'; } catch { /* O tema claro continua sendo o padrão. */ }

  function todayISO() {
    const date = new Date();
    return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
  }

  const today = todayISO();

  function readArray(key) {
    try {
      const value = JSON.parse(localStorage.getItem(key) || '[]');
      return Array.isArray(value) ? value.filter((entry) => entry && typeof entry === 'object') : [];
    } catch {
      return [];
    }
  }

  function setConnectionStatus(connected, message) {
    connectedToServer = connected;
    const status = $('#server-status');
    status.textContent = message || (connected ? 'Sincronizado' : 'Servidor indisponível');
    status.classList.toggle('connected', connected);
    status.classList.toggle('disconnected', !connected);
    status.title = connected ? 'Conectado ao banco Supabase. Clique para sincronizar agora.' : 'Sem conexão com o banco Supabase. Clique para tentar novamente.';
  }

  async function apiRequest(url, options = {}) {
    try {
      if (!supabaseClient) throw new Error('Configure a URL do projeto e a Publishable Key em supabase-config.js.');
      const requestScope = inventoryScope;
      const requestEpoch = inventoryEpoch;
      const stockRpc = (name, args = {}) => requestScope === 'dexco'
        ? supabaseClient.rpc('stock_inventory_rpc', {p_inventory: requestScope, p_function: name, p_args: args})
        : supabaseClient.rpc(name, args);
      const method = options.method || 'GET';
      const payload = options.body ? JSON.parse(options.body) : {};
      const itemAction = url.match(/^\/api\/items\/([^/]+)(?:\/(archive))?$/);
      let request;
      const supplierAction = url.match(/^\/api\/suppliers\/([^/]+)$/);
      if (method === 'POST' && url === '/api/categories') {
        request = stockRpc('create_stock_category', {p_name: payload.name, p_sizes: payload.sizes, p_requires_ca: payload.requiresCa});
      } else if (method === 'POST' && url === '/api/purchase-documents') {
        request = stockRpc('attach_stock_purchase_document', { p_request_id: payload.requestId, p_target_type: payload.targetType, p_target_id: payload.targetId, p_object_path: payload.document.path, p_file_name: payload.document.name, p_mime_type: payload.document.type, p_file_size: payload.document.size });
      } else if (method === 'POST' && url === '/api/suppliers') {
        request = stockRpc('create_stock_supplier', { p_name: payload.name, p_address: payload.address || '', p_contact_name: payload.contactName || '', p_contact: payload.contact || '' });
      } else if (method === 'PATCH' && supplierAction) {
        request = stockRpc('update_stock_supplier', { p_id: decodeURIComponent(supplierAction[1]), p_name: payload.name, p_address: payload.address || '', p_contact_name: payload.contactName || '', p_contact: payload.contact || '' });
      } else if (method === 'DELETE' && supplierAction) {
        request = stockRpc('delete_stock_supplier', { p_id: decodeURIComponent(supplierAction[1]) });
      } else if (method === 'GET' && url === '/api/state') {
        request = stockRpc('stock_state');
      } else if (method === 'POST' && url === '/api/bootstrap') {
        if (requestScope !== 'real') throw new Error('A importação de backup pertence ao estoque Grupo Real.');
        request = stockRpc('seed_stock_backup', { p_payload: payload });
      } else if (method === 'POST' && url === '/api/items') {
        request = stockRpc('create_stock_item_with_document', {
          p_request_id: payload.requestId, p_category: payload.category, p_size: payload.size, p_quantity: payload.quantity, p_minimum: payload.minimum, p_ca: payload.ca, p_supplier_id: payload.supplierId || null, p_object_path: payload.document?.path || null, p_file_name: payload.document?.name || null, p_mime_type: payload.document?.type || null, p_file_size: payload.document?.size || null,
        });
      } else if (method === 'PATCH' && itemAction && !itemAction[2]) {
        request = stockRpc('update_stock_item_with_supplier', {
          p_item_id: decodeURIComponent(itemAction[1]), p_category: payload.category, p_size: payload.size, p_minimum: payload.minimum, p_ca: payload.ca, p_supplier_id: payload.supplierId || null,
        });
      } else if (method === 'POST' && itemAction?.[2] === 'archive') {
        request = stockRpc('archive_stock_item', { p_item_id: decodeURIComponent(itemAction[1]) });
      } else if (method === 'DELETE' && itemAction && !itemAction[2]) {
        request = stockRpc('delete_stock_item', { p_item_id: decodeURIComponent(itemAction[1]) });
      } else if (method === 'POST' && url === '/api/movements') {
        request = payload.type === 'entrada'
          ? stockRpc('replenish_stock_item_with_document', { p_request_id: payload.requestId, p_item_id: payload.itemId, p_quantity: payload.quantity, p_date: payload.date, p_note: payload.note || '', p_object_path: payload.document?.path || null, p_file_name: payload.document?.name || null, p_mime_type: payload.document?.type || null, p_file_size: payload.document?.size || null })
          : stockRpc('create_stock_movement', {
          p_item_id: payload.itemId, p_type: payload.type, p_quantity: payload.quantity, p_date: payload.date, p_note: payload.note || '',
        });
      } else {
        throw new Error('Operação do estoque não reconhecida.');
      }
      const { data: result, error } = await request;
      if (error) throw Object.assign(new Error(error.message || 'O Supabase não conseguiu concluir a operação.'), { code: error.code });
      if (!result || typeof result !== 'object') throw new Error('O Supabase retornou uma resposta vazia. Confira se o SQL de instalação foi executado.');
      if (requestEpoch !== inventoryEpoch || requestScope !== inventoryScope) return result;
      if (requestScope === 'dexco' && result.inventory !== 'dexco') throw new Error('A resposta não corresponde ao estoque Dexco.');
      if (Array.isArray(result.items) && Array.isArray(result.movements)) {
        items = result.items;
        if (Array.isArray(result.categories)) syncCategories(result.categories);
        purchaseDocuments = Array.isArray(result.purchaseDocuments) ? result.purchaseDocuments : [];
        suppliers = Array.isArray(result.suppliers) ? result.suppliers : [];
        movements = result.movements;
        dataRevision = Number(result.revision ?? dataRevision);
      }
      setConnectionStatus(true);
      return result;
    } catch (error) {
      if (error instanceof TypeError) setConnectionStatus(false);
      throw error;
    }
  }

  async function refreshServerState(shouldRender = true) {
    const previousRevision = dataRevision;
    const state = await apiRequest('/api/state');
    if (shouldRender && Number(state.revision) !== previousRevision) renderAll();
    return state;
  }

  function downloadLegacyBackup() {
    const payload = { version: 1, items: legacyItems, movements: legacyMovements };
    if (!legacyItems.length && !legacyMovements.length) {
      showToast('Não há dados locais antigos neste navegador para exportar.');
      return;
    }
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([JSON.stringify(payload, null, 2)], { type: 'application/json' }));
    link.download = `backup-estoque-grupo-real-${today}.json`;
    document.body.append(link);
    link.click();
    const objectUrl = link.href;
    link.remove();
    setTimeout(() => URL.revokeObjectURL(objectUrl), 0);
    showToast('Backup local baixado. Importe esse arquivo no servidor central.');
  }

  function escapeHtml(value) {
    return String(value ?? '').replace(/[&<>"']/g, (char) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]);
  }

  function formatNumber(value) {
    return new Intl.NumberFormat('pt-BR').format(Number(value) || 0);
  }

  function formatDate(date) {
    return new Intl.DateTimeFormat('pt-BR', { dateStyle: 'long' }).format(new Date(`${date}T12:00:00`));
  }

  function itemName(item) {
    return categoryNames[item.category] || item.category || 'Item';
  }

  function categoryLabel(category) {
    return categoryNames[category] || category;
  }

  function itemDescription(item) {
    const ca = stockCaNumber(item);
    return `${itemName(item)}${item.size ? ` · ${item.size}` : ''}${ca ? ` · CA ${ca}` : ''}${item.supplier_id ? ` · ${supplierName(item)}` : ''}`;
  }

  function normalizeSearchText(value) {
    return String(value ?? '').toLocaleLowerCase('pt-BR').normalize('NFD').replace(/[\u0300-\u036f]/g, '');
  }

  function requiresCa(category) { return categoryRecords.find(c => c.name === category)?.requires_ca ?? !['Camiseta curta','Camiseta longa','Calças','Camisas'].includes(category); }
  function stockCaNumber(item) {
    const ca = String(item.ca ?? '').trim();
    return requiresCa(item.category) && /^[0-9]{1,20}$/.test(ca) && !/^0+$/.test(ca) ? ca : '';
  }

  function caLabel(item) {
    if (!requiresCa(item.category)) return '—';
    return stockCaNumber(item) || (/^0+$/.test(String(item.ca ?? '').trim()) ? 'Sem CA' : 'Não informado');
  }

  function caCell(item) {
    const ca = stockCaNumber(item);
    if (!ca) return escapeHtml(caLabel(item));
    const url = 'https://consultaca.com/' + ca.replace(/^0+/, '');
    return `<span class="stock-ca-number">${ca}</span><a class="stock-ca-link" href="${url}" target="_blank" rel="noopener noreferrer" aria-label="Consultar CA ${ca} (abre em outra janela)">Consultar CA</a>`;
  }
  function updateCaField(category) { const enabled = requiresCa(category); $('#item-ca-field').hidden = !enabled; $('#item-ca').disabled = !enabled; $('#item-ca').required = enabled; }
  function syncCategories(records) {
    categoryRecords = records;
    currentCategories.splice(0, currentCategories.length, ...records.filter(c => !c.legacy).map(c => c.name));
    categories.splice(0, categories.length, ...records.map(c => c.name), ...items.map(i => i.category).filter(c => !records.some(r => r.name === c)));
    for (const record of records) categorySizes[record.name] = record.sizes || [];
    for (const id of ['catalog-category','movement-category-filter']) {
      const select = $('#' + id), previous = select.value;
      select.innerHTML = '<option value="todos">Todas as categorias</option>' + currentCategories.map(c => '<option value="' + escapeHtml(c) + '">' + escapeHtml(c) + '</option>').join('');
      select.value = currentCategories.includes(previous) ? previous : 'todos';
    }
  }
  function updateSizeOptions(category, selectedSize = '') {
    updateCaField(category);
    const field = $('#item-size-field');
    const select = $('#item-size');
    const customInput = $('#item-size-custom');
    const options = categorySizes[category] || [];
    const hasSize = options.length > 0;
    field.hidden = Boolean(category) && !hasSize;
    select.disabled = !hasSize;
    select.required = hasSize;
    customInput.hidden = true;
    customInput.required = false;
    customInput.value = '';

    if (!hasSize) {
      select.innerHTML = category ? '<option value="">Tamanho não se aplica</option>' : '<option value="">Selecione uma categoria primeiro</option>';
      select.value = '';
      return;
    }

    select.innerHTML = '<option value="" disabled selected>Selecione um tamanho</option>'
      + options.map((size) => `<option value="${escapeHtml(size)}">${escapeHtml(size)}</option>`).join('')
      + `<option value="${customSizeValue}">Outro tamanho...</option>`;
    if (selectedSize && options.includes(selectedSize)) {
      select.value = selectedSize;
    } else if (selectedSize) {
      select.value = customSizeValue;
      customInput.value = selectedSize;
      customInput.hidden = false;
      customInput.required = true;
      select.required = false;
    } else {
      select.value = '';
    }
  }

  function updateCustomSizeField() {
    const isCustom = $('#item-size').value === customSizeValue;
    const customInput = $('#item-size-custom');
    customInput.hidden = !isCustom;
    customInput.required = isCustom;
    $('#item-size').required = !isCustom && !$('#item-size-field').hidden;
    if (!isCustom) customInput.value = '';
    if (isCustom) requestAnimationFrame(() => customInput.focus());
  }

  function applyTheme() {
    const dark = theme === 'dark';
    document.body.classList.toggle('theme-dark', dark);
    $('#theme-label').textContent = dark ? 'Modo claro' : 'Modo escuro';
    $('#theme-toggle').setAttribute('aria-pressed', String(dark));
    $('#theme-toggle').setAttribute('aria-label', dark ? 'Ativar tema claro' : 'Ativar tema escuro');
    document.querySelectorAll('.theme-toggle .icon-moon').forEach((icon) => { icon.hidden = dark; });
    document.querySelectorAll('.theme-toggle .icon-sun').forEach((icon) => { icon.hidden = !dark; });
    document.querySelector('meta[name="theme-color"]').content = dark ? '#171a1f' : '#b82420';
  }

  function stockStatus(item) {
    const quantity = Number(item.quantity) || 0;
    if (quantity === 0) return { label: 'Sem estoque', className: 'status-out' };
    return { label: 'Disponível', className: 'status-ok' };
  }

  function itemGraphic(category) {
    const shirt = '<path d="m7 4 5-2 5 2 4 4-3 4-2-1v10H8V11l-2 1-3-4 4-4Z"/><path d="m9 3 3 4 3-4"/>';
    const pants = '<path d="M7 3h10l1.5 18h-5L12 11l-1.5 10h-5L7 3Z"/><path d="M7 7h10"/>';
    const boots = '<path d="M7 3h5v9l3.5 3.5 5.5 1.2V21H4v-4l2.5-2.5L7 3Z"/><path d="M4 18h17"/>';
    const helmet = '<path d="M4 14a8 8 0 0 1 16 0v2H4v-2Z"/><path d="M3 16h18v3H3zM12 6v5"/>';
    const glasses = '<path d="M3 10h18l-1.5 7h-5L12 14l-2.5 3h-5L3 10Z"/><path d="M3 12H2m20 0h-1M8 10l1 2m7-2-1 2"/>';
    const glove = '<path d="M6 21c-1 0-2-1-2-2V9a1.5 1.5 0 0 1 3 0V6a1.5 1.5 0 0 1 3 0V4a1.5 1.5 0 0 1 3 0v2a1.5 1.5 0 0 1 3 0v5l1.5-1.5a1.5 1.5 0 0 1 2.5 1.2l-.7 5.3a6 6 0 0 1-6 5H6Z"/>';
    const shield = '<path d="M12 3 20 6v5c0 5-3.4 8.5-8 10-4.6-1.5-8-5-8-10V6l8-3Z"/><path d="M8 9h8M8 12h8M9 15h6"/>';
    const belt = '<path d="M4 5h16v4H4zM6 9v10m12-10v10M6 14h12M9 19h6"/><rect x="10" y="5" width="4" height="4"/>';
    const raincoat = '<path d="m7 5 5-2 5 2 3 4-3 2-1-1v11H8V10l-1 1-3-2 3-4Z"/><path d="M9 4 7 8m8-4 2 4M12 8v13"/>';
    const drawings = {
      'Camiseta curta': shirt, 'Camiseta longa': shirt, Camisas: shirt,
      Calças: pants,
      'Botas PVC': boots, 'Botas comuns': boots, Botas: boots,
      'Capacete branco': helmet, 'Capacete amarelo': helmet, 'Capacete branco completo': helmet, Capacetes: helmet,
      'Óculos de grau': glasses, 'Óculos escuro': glasses, 'Óculos transparente': glasses, 'Protetor ocular': glasses, Óculos: glasses,
      'Luva branca': glove, 'Luva colorida': glove, Luvas: glove,
      'Capa de chuva': raincoat, 'Protetor facial': shield,
      'Cinturão paraquedista': belt, 'Protetor lombar': belt,
    };
    return `<svg viewBox="0 0 24 24" fill="none" aria-hidden="true">${drawings[category] || '<path d="m12 3 9 5-9 5-9-5 9-5ZM3 8v9l9 5 9-5V8M12 13v9"/>'}</svg>`;
  }

  function activeItems() {
    return items.filter((item) => !item.archivedOn);
  }

  function balanceOn(item, date) {
    if (date < item.startDate) return null;
    if (item.archivedOn && date > item.archivedOn) return null;
    return Number(item.initialQuantity || 0) + movements
      .filter((movement) => movement.itemId === item.id && movement.date <= date)
      .reduce((balance, movement) => balance + (movement.type === 'entrada' ? Number(movement.quantity) : -Number(movement.quantity)), 0);
  }

  function rowActions(item) {
    const label = escapeHtml(itemDescription(item));
    const restockAction = `<button class="icon-button" type="button" data-action="restock" data-id="${escapeHtml(item.id)}" aria-label="Repor estoque de ${label}" title="Repor estoque"><svg viewBox="0 0 24 24" fill="none"><path d="M12 5v14M5 12h14"/></svg></button>`;
    const archiveAction = Number(item.quantity) === 0 ? `<button class="icon-button" type="button" data-action="archive" data-id="${escapeHtml(item.id)}" aria-label="Arquivar ${label}" title="Arquivar item sem saldo"><svg viewBox="0 0 24 24" fill="none"><path d="M4 7h16M5 7l1 14h12l1-14M9 7V4h6v3M9 11v6m6-6v6"/></svg></button>` : '';
    const deleteAction = `<button class="icon-button danger" type="button" data-action="delete" data-id="${escapeHtml(item.id)}" aria-label="Excluir ${label}" title="Excluir item e movimentações"><svg viewBox="0 0 24 24" fill="none"><path d="M4 7h16M10 11v6m4-6v6M5 7l1 14h12l1-14M9 7V4h6v3"/></svg></button>`;
    if (inventoryScope === 'dexco') return `<div class="row-actions"><button class="button button-outline dexco-delete-button" type="button" data-action="delete" data-id="${escapeHtml(item.id)}" aria-label="Excluir ${label} da Dexco">Excluir</button></div>`;
    return `<div class="row-actions"><button class="icon-button" type="button" data-action="edit" data-id="${escapeHtml(item.id)}" aria-label="Editar ${label}" title="Editar item"><svg viewBox="0 0 24 24" fill="none"><path d="m14 5 5 5M4 20l4.5-1 10-10a2.12 2.12 0 0 0-3-3l-10 10L4 20Z"/></svg></button>${restockAction}${archiveAction}${deleteAction}</div>`;
  }

  function renderCurrentStock() {
    const query = $('#search').value.trim().toLocaleLowerCase('pt-BR');
    const visibleItems = activeItems().filter((item) => `${itemDescription(item)} ${item.category} ${item.size}`.toLocaleLowerCase('pt-BR').includes(query));
    const products = activeItems();
    const totalPieces = products.reduce((sum, item) => sum + (Number(item.quantity) || 0), 0);
    $('#stat-items').textContent = String(products.length);
    $('#stat-quantity').textContent = formatNumber(totalPieces);
    $('#stat-out-today').textContent = String(new Set(movements.filter((movement) => movement.type === 'saida' && movement.date === today).map((movement) => movement.itemId)).size);
    $('#nav-count').textContent = String(products.length);
    $('#result-count').textContent = `${visibleItems.length} ${visibleItems.length === 1 ? 'item' : 'itens'}`;

    body.innerHTML = visibleItems.map((item) => {
      const status = stockStatus(item);
      return `<tr>
        <td><div class="item-cell"><span class="item-avatar">${itemGraphic(item.category)}</span><span><span class="item-name">${escapeHtml(itemName(item))}</span><span class="item-meta">${escapeHtml(categoryLabel(item.category))}</span></span></div></td>
        <td>${item.size ? escapeHtml(item.size) : '—'}</td>
        <td>${caCell(item)}</td><td>${escapeHtml(supplierName(item))}</td><td>${itemReceiptCell(item)}</td>
        <td><span class="qty">${formatNumber(item.quantity)}</span><span class="qty-unit">peças</span></td>
        <td><span class="status ${status.className}">${status.label}</span></td>
        <td>${rowActions(item)}</td>
      </tr>`;
    }).join('');
    const hasItems = visibleItems.length > 0;
    body.hidden = !hasItems;
    $('.current-table').hidden = !hasItems;
    $('#empty-state').hidden = hasItems;
    if (!hasItems) {
      const hasProducts = products.length > 0;
      $('#empty-title').textContent = hasProducts ? 'Nenhum item encontrado' : 'Seu estoque começa aqui';
      $('#empty-copy').textContent = hasProducts ? 'Tente buscar por outro nome, categoria ou tamanho.' : 'Cadastre seu primeiro uniforme ou equipamento para começar.';
      $('#empty-add').hidden = hasProducts;
    }
  }

  function renderCatalog() {
    const selectedCategory = $('#catalog-category').value;
    const availableSizes = [...new Map(activeItems()
      .filter((item) => selectedCategory === 'todos' || item.category === selectedCategory)
      .map((item) => String(item.size || '').trim())
      .filter(Boolean)
      .map((size) => [size.toLocaleLowerCase('pt-BR'), size])).values()]
      .sort((a, b) => a.localeCompare(b, 'pt-BR', { numeric: true, sensitivity: 'base' }));
    const oldSize = $('#catalog-size').value;
    $('#catalog-size').innerHTML = '<option value="todos">Todos os tamanhos</option>' + availableSizes
      .map((size) => `<option value="${escapeHtml(size)}">${escapeHtml(size)}</option>`).join('');
    $('#catalog-size').value = availableSizes.includes(oldSize) ? oldSize : 'todos';

    const query = $('#catalog-search').value.trim().toLocaleLowerCase('pt-BR');
    const chosenSize = $('#catalog-size').value;
    const filtered = activeItems().filter((item) => {
      const matchesCategory = selectedCategory === 'todos' || item.category === selectedCategory;
      const matchesSize = chosenSize === 'todos' || String(item.size || '').trim().toLocaleLowerCase('pt-BR') === chosenSize.toLocaleLowerCase('pt-BR');
      return matchesCategory && matchesSize && `${itemDescription(item)} ${item.category} ${item.size}`.toLocaleLowerCase('pt-BR').includes(query);
    });
    const orderedItems = [...filtered].sort((a, b) => categories.indexOf(a.category) - categories.indexOf(b.category)
      || itemName(a).localeCompare(itemName(b), 'pt-BR', { sensitivity: 'base' })
      || String(a.size || '').localeCompare(String(b.size || ''), 'pt-BR', { numeric: true, sensitivity: 'base' }));
    const groups = categories.map((category) => [category, orderedItems.filter((item) => item.category === category)]).filter(([, group]) => group.length);

    catalogBody.innerHTML = groups.map(([category, group]) => `
      <tr class="category-divider"><th colspan="8"><span class="category-marker"></span>${escapeHtml(categoryLabel(category))}<span class="category-total">${group.length} ${group.length === 1 ? 'item' : 'itens'}</span></th></tr>
      ${group.map((item) => {
        const status = stockStatus(item);
        return `<tr>
          <td><div class="item-cell"><span class="item-avatar">${itemGraphic(item.category)}</span><span class="item-name">${escapeHtml(itemName(item))}</span></div></td>
          <td>${item.size ? escapeHtml(item.size) : '<span class="unspecified">Não se aplica</span>'}</td>
          <td>${caCell(item)}</td><td>${escapeHtml(supplierName(item))}</td><td>${itemReceiptCell(item)}</td>
          <td><span class="qty">${formatNumber(item.quantity)}</span><span class="qty-unit">peças</span></td>
          <td><span class="status ${status.className}">${status.label}</span></td>
          <td>${rowActions(item)}</td>
        </tr>`;
      }).join('')}`).join('');
    $('#catalog-result-count').textContent = `${filtered.length} ${filtered.length === 1 ? 'item' : 'itens'} · ${groups.length} ${groups.length === 1 ? 'categoria' : 'categorias'}`;
    $('.catalog-table-scroll').hidden = filtered.length === 0;
    $('#catalog-empty').hidden = filtered.length > 0;
    if (!filtered.length) {
      const hasItems = activeItems().length > 0;
      $('#catalog-empty-title').textContent = hasItems ? 'Nenhum item encontrado' : 'Nenhum item cadastrado';
      $('#catalog-empty-copy').textContent = hasItems ? 'Tente alterar os filtros de categoria, tamanho ou busca.' : 'Cadastre itens para organizar o estoque por categoria e tamanho.';
      $('#catalog-add').hidden = hasItems;
      importBackupButton.hidden = items.length > 0 || !connectedToServer;
    }
  }

  function renderHistory() {
    const date = $('#history-date').value || today;
    const itemsForDate = items.map((item) => ({ item, balance: balanceOn(item, date) })).filter(({ balance }) => balance !== null);
    const initialReceipts = items.filter((item) => item.startDate === date).map((item) => ({ id: 'initial:' + item.id, itemId: item.id, type: 'entrada', quantity: Number(item.initialQuantity || 0), date: item.startDate, recordedAt: item.createdAt || '', note: '', isInitial: true }));
    const dayMovements = [...initialReceipts, ...movements.filter((movement) => movement.date === date)].sort((a, b) => String(a.recordedAt).localeCompare(String(b.recordedAt)));
    const total = itemsForDate.reduce((sum, entry) => sum + entry.balance, 0);
    const unitsIn = dayMovements.filter((movement) => movement.type === 'entrada').reduce((sum, movement) => sum + Number(movement.quantity), 0);
    const unitsOut = dayMovements.filter((movement) => movement.type === 'saida').reduce((sum, movement) => sum + Number(movement.quantity), 0);
    $('#history-total').textContent = formatNumber(total);
    $('#history-in').textContent = formatNumber(unitsIn);
    $('#history-out').textContent = formatNumber(unitsOut);
    $('#history-date-label').textContent = formatDate(date);

    const groups = categories.map((category) => [category, itemsForDate.filter(({ item }) => item.category === category)]).filter(([, group]) => group.length);
    historyBody.innerHTML = groups.map(([category, group]) => {
      const categoryTotal = group.reduce((sum, entry) => sum + entry.balance, 0);
      const rows = [...group].sort((a, b) => String(a.item.size || '').localeCompare(String(b.item.size || ''), 'pt-BR', { numeric: true, sensitivity: 'base' })).map(({ item, balance }) => `<tr>
        <td><div class="item-cell"><span class="item-avatar">${itemGraphic(item.category)}</span><span class="item-name">${escapeHtml(itemDescription(item))}</span></div></td>
        <td><strong>${formatNumber(balance)}</strong><span class="qty-unit">peças</span></td>
      </tr>`).join('');
      return `<tr class="category-divider"><th colspan="2"><span class="category-marker"></span>${escapeHtml(categoryLabel(category))}<span class="category-total">${formatNumber(categoryTotal)} peças</span></th></tr>${rows}`;
    }).join('');
    $('.history-table').hidden = itemsForDate.length === 0;
    $('#history-balance-empty').hidden = itemsForDate.length > 0;
    $('#history-balance-empty-title').textContent = items.length ? 'Nenhum item cadastrado nessa data' : 'Nenhum item cadastrado';
    $('#history-balance-empty-copy').textContent = `O histórico começa em ${earliestDate() ? formatDate(earliestDate()) : 'quando o primeiro item for cadastrado'}.`;

    movementHistoryBody.innerHTML = dayMovements.map((movement) => {
      const item = items.find((entry) => entry.id === movement.itemId);
      const isEntry = movement.type === 'entrada';
      const time = movement.recordedAt ? new Intl.DateTimeFormat('pt-BR', { hour: '2-digit', minute: '2-digit' }).format(new Date(movement.recordedAt)) : '—';
      const kind = movement.isInitial ? 'Cadastro inicial' : isEntry ? 'Entrada' : 'Saída';
      const receipt = purchaseDocuments.find((entry) => movement.isInitial ? entry.item_id === movement.itemId : entry.movement_id === movement.id);
      const receiptLink = receipt ? `<button class="button button-outline receipt-link" type="button" data-receipt-id="${escapeHtml(receipt.id)}">Ver nota fiscal</button>` : isEntry ? `<button class="button button-outline receipt-link" type="button" data-attach-type="${movement.isInitial ? 'initial' : 'movement'}" data-attach-target="${escapeHtml(movement.isInitial ? movement.itemId : movement.id)}">Anexar nota fiscal</button>` : '';
      const note = (movement.note ? `<span class="history-note">${escapeHtml(movement.note)}</span>` : '') + receiptLink;
      return `<tr class="movement-row"><td class="history-time">${time}</td><td><div class="history-event"><span class="item-name">${item ? escapeHtml(itemDescription(item)) : 'Item removido'}</span><span class="history-event-meta"><span class="movement-kind ${isEntry ? 'kind-in' : 'kind-out'}">${kind}</span>${note}</span></div></td><td><strong class="movement-quantity ${isEntry ? 'kind-in' : 'kind-out'}">${isEntry ? '+' : '−'}${formatNumber(movement.quantity)}</strong><span class="qty-unit">peças</span></td></tr>`;
    }).join('');
    $('.movement-table').hidden = dayMovements.length === 0;
    $('#history-movement-empty').hidden = dayMovements.length > 0;
  }

  function earliestDate() {
    const dates = items.map((item) => item.startDate).filter(Boolean).sort();
    return dates[0] || '';
  }

  function renderAll() {
    renderInventoryContext();
    renderSuppliers();
    renderSupplierOptions();
    renderCurrentStock();
    renderCatalog();
    const firstDate = earliestDate() || today;
    $('#history-date').min = firstDate;
    $('#history-date').max = today;
    if (!$('#history-date').value) $('#history-date').value = today;
    renderHistory();
  }

  function showToast(message) {
    toast.textContent = message;
    toast.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toast.classList.remove('show'), 3200);
  }

  function inventoryName() { return inventoryScope === 'dexco' ? 'Dexco' : 'Grupo Real'; }
  function renderInventoryContext() {
    const dexco = inventoryScope === 'dexco';
    document.body.dataset.inventory = inventoryScope;
    for (const id of ['register-restock','register-movement','open-outgoing-report','history-movement']) $('#' + id).hidden = dexco;
    $('#stat-out-today').closest('.stat-card').hidden = dexco;
    $('#stock-page-title').textContent = inventoryScope === 'dexco' ? 'Estoque Dexco' : 'Estoque atual';
    $('#stock-page-subtitle').textContent = inventoryScope === 'dexco' ? 'Registre e consulte os uniformes que estão na Dexco.' : 'Veja quantas peças estão disponíveis neste momento.';
    $('#inventory-context-name').textContent = 'Estoque em consulta: ' + inventoryName();
    $('#inventory-context').classList.toggle('is-dexco', inventoryScope === 'dexco');
    $('#inventory-context').hidden = currentView === 'suppliers';
    $('#inventory-context-switch').textContent = inventoryScope === 'dexco' ? 'Ver estoque Grupo Real' : 'Ver estoque Dexco';
    for (const id of ['inventory-modal-context','movement-inventory-context']) $('#' + id).textContent = 'Estoque: ' + inventoryName();
    $('#outgoing-title').textContent = 'Relatório de saídas · ' + inventoryName();
    importBackupButton.hidden = inventoryScope !== 'real';
  }
  async function switchInventory(nextScope, view) {
    if (switchingInventory) return;
    const previousScope = inventoryScope;
    switchingInventory = true;
    inventoryScope = nextScope;
    inventoryEpoch++;
    dataRevision = -1;
    items = []; movements = []; purchaseDocuments = [];
    $('#search').value = ''; $('#catalog-search').value = '';
    $('#catalog-category').value = 'todos'; $('#catalog-size').value = 'todos';
    $('#history-date').value = today;
    document.querySelectorAll('.page-wrap,.nav-list,#inventory-context-switch').forEach(el => el.inert = true);
    $('#inventory-switch-status').hidden = false;
    $('#inventory-switch-status').textContent = 'Carregando estoque ' + inventoryName() + '…';
    showView(view);
    renderAll();
    try {
      await apiRequest('/api/state');
      renderAll();
    } catch(error) {
      inventoryScope = previousScope; inventoryEpoch++;
      items = []; movements = []; purchaseDocuments = []; dataRevision = -1;
      showView(previousScope === 'dexco' ? 'dexco' : 'dashboard');
      try { await apiRequest('/api/state'); } catch { setConnectionStatus(false); }
      renderAll();
      showToast('Não foi possível abrir o estoque solicitado. ' + error.message);
    } finally {
      switchingInventory = false;
      document.querySelectorAll('.page-wrap,.nav-list,#inventory-context-switch').forEach(el => el.inert = false);
      $('#inventory-switch-status').hidden = true;
    }
  }
  function setView(view) {
    if (switchingInventory) return;
    const targetScope = view === 'dexco' ? 'dexco' : view === 'dashboard' ? 'real' : inventoryScope;
    if (targetScope !== inventoryScope) return switchInventory(targetScope, view);
    showView(view);
  }
  function showView(view) {
    currentView = view;
    const sectionView = view === 'dexco' ? 'dashboard' : view;
    const sections = { dashboard: $('.page-wrap:not(.secondary-view)'), inventory: $('#inventory-view'), history: $('#history-view'), suppliers: $('#suppliers-view') };
    Object.entries(sections).forEach(([name, section]) => { section.hidden = name !== sectionView; });
    const titles = { dashboard: 'Estoque atual', inventory: 'Itens cadastrados', history: 'Histórico por dia', suppliers: 'Fornecedores' };
    $('#breadcrumb-title').textContent = view === 'dexco' ? 'Estoque Dexco' : titles[view] || titles.dashboard;
    document.querySelectorAll('.nav-link[data-view]').forEach((button) => {
      const selected = button.dataset.view === view;
      button.classList.toggle('active', selected);
      if (selected) button.setAttribute('aria-current', 'page');
      else button.removeAttribute('aria-current');
    });
    if (view === 'history') renderHistory();
    renderInventoryContext();
  }

  function openItemModal(item) {
    if (itemPending) return;
    itemForm.reset();
    itemForm.querySelectorAll('input, select').forEach((input) => { input.disabled = false; });
    Object.assign(initialAttachment, { requestId: crypto.randomUUID(), upload: null, unknown: false });
    $('#item-document-field').hidden = Boolean(item);
    $('#remove-item-document').disabled = false;
    $('#item-new-category').disabled = false;
    $('#item-new-supplier').disabled = false;
    showAttachmentSelection('item-document', 'item-document-name', 'remove-item-document', 'form-message');
    $('#form-message').hidden = true;
    $('#item-id').value = item?.id || '';
    $('#modal-title').textContent = item ? 'Editar item' : 'Cadastrar item';
    $('#inventory-modal-context').textContent = 'Estoque: ' + inventoryName();
    $('#save-item').lastChild.textContent = item ? 'Salvar alterações' : 'Cadastrar item';
    const categorySelect = $('#item-category');
    categorySelect.innerHTML = '<option value="" disabled selected>Selecione uma categoria</option>'
      + currentCategories.map((category) => `<option value="${escapeHtml(category)}">${escapeHtml(category)}</option>`).join('')
      + (item && legacyCategories.includes(item.category) ? `<option value="${escapeHtml(item.category)}">${escapeHtml(categoryNames[item.category])}</option>` : '');
    categorySelect.value = item?.category || '';
    updateSizeOptions(item?.category || '', item?.size || '');
    $('#item-ca').value = item?.ca || '';
    renderSupplierOptions(item?.supplier_id || '');
    $('#item-quantity').value = item?.quantity ?? '';
    $('#item-quantity').readOnly = Boolean(item);
    $('#quantity-label').textContent = 'Quantidade';
    $('#quantity-hint').hidden = inventoryScope === 'dexco' ? false : !item;
    $('#quantity-hint').textContent = inventoryScope === 'dexco' ? 'Se este item já estiver na Dexco, a quantidade informada será acrescentada ao saldo.' : 'Use Repor estoque para receber peças e Registrar saída para retirar.';
    itemModal.hidden = false;
    document.body.style.overflow = 'hidden';
    requestAnimationFrame(() => $('#item-category').focus());
  }

  function closeItemModal() {
    if (itemPending) return;
    discardPendingReceipt(initialAttachment);
    itemModal.hidden = true;
    document.body.style.overflow = movementModal.hidden ? '' : 'hidden';
  }

  function updateMovementItemHint() {
    const item = items.find((candidate) => candidate.id === $('#movement-item').value);
    const dateInput = $('#movement-date');
    if (!item) {
      dateInput.removeAttribute('min');
      const filterHasResults = $('#movement-item').options.length > 1;
      $('#movement-current-balance').textContent = activeItems().length === 0
        ? 'Cadastre um item antes de registrar uma saída.'
        : filterHasResults ? 'Selecione um item para ver o saldo.' : 'Nenhum item com saldo disponível corresponde aos filtros.';
      return;
    }
    dateInput.min = item.startDate;
    $('#movement-current-balance').textContent = `Saldo atual: ${formatNumber(item.quantity)} peças.`;
    if (dateInput.value < item.startDate) dateInput.value = item.startDate;
  }

  function renderMovementItemOptions(preserveSelection = false) {
    const select = $('#movement-item');
    const previousId = preserveSelection ? select.value : '';
    const category = $('#movement-category-filter').value;
    const query = normalizeSearchText($('#movement-item-search').value.trim());
    const available = activeItems().filter((item) => {
      const matchesCategory = category === 'todos' || item.category === category;
      const searchable = normalizeSearchText(`${itemDescription(item)} ${item.category} ${item.size || ''}`);
      return matchesCategory && searchable.includes(query) && (movementType === 'entrada' || Number(item.quantity) > 0);
    }).sort((a, b) => categories.indexOf(a.category) - categories.indexOf(b.category)
      || String(a.size || '').localeCompare(String(b.size || ''), 'pt-BR', { numeric: true, sensitivity: 'base' }));
    const groups = categories.map((name) => [name, available.filter((item) => item.category === name)]).filter(([, group]) => group.length);
    const options = groups.map(([name, group]) => `<optgroup label="${escapeHtml(categoryLabel(name))}">${group.map((item) => {
      const description = itemDescription(item);
      return `<option value="${escapeHtml(item.id)}">${escapeHtml(description)} — ${formatNumber(item.quantity)} peças</option>`;
    }).join('')}</optgroup>`).join('');
    select.innerHTML = `<option value="" disabled selected>${available.length ? 'Selecione um item' : 'Nenhum item encontrado'}</option>${options}`;
    if (available.some((item) => item.id === previousId)) select.value = previousId;
    $('#movement-form button[type="submit"]').disabled = available.length === 0;
    updateMovementItemHint();
  }

  function openMovementModal(type = 'saida', itemId = '') {
    if (inventoryScope === 'dexco') return;
    $('#movement-inventory-context').textContent = 'Estoque: ' + inventoryName();
    if (movementPending) return;
    movementType = type === 'entrada' ? 'entrada' : 'saida';
    const restocking = movementType === 'entrada';
    $('#movement-title').textContent = restocking ? 'Repor estoque' : 'Registrar saída';
    $('#movement-subtitle').textContent = restocking ? 'Confira o item, o CA e o fornecedor. Informe quantas peças chegaram.' : 'Escolha o item e a quantidade que será retirada do estoque.';
    $('#movement-form button[type="submit"]').textContent = restocking ? 'Confirmar reposição' : 'Registrar saída';
    $('#movement-note').placeholder = restocking ? 'Ex.: Compra recebida, nota fiscal ou pedido' : 'Ex.: Entrega para equipe de manutenção';
    movementForm.reset();
    movementForm.querySelectorAll('input, select').forEach((input) => { input.disabled = false; });
    $('#remove-movement-document').disabled = false;
    restockAttachment.requestId = crypto.randomUUID();
    restockAttachment.upload = null;
    restockAttachment.unknown = false;
    $('#movement-document-field').hidden = !restocking;
    showSelectedReceipt();
    $('#movement-message').hidden = true;
    $('#movement-category-filter').value = 'todos';
    $('#movement-item-search').value = '';
    $('#movement-date').value = today;
    $('#movement-date').max = today;
    $('#movement-date').removeAttribute('min');
    renderMovementItemOptions();
    if (itemId && [...$('#movement-item').options].some((option) => option.value === itemId)) {
      $('#movement-item').value = itemId;
      updateMovementItemHint();
    }
    movementModal.hidden = false;
    document.body.style.overflow = 'hidden';
    requestAnimationFrame(() => $('#movement-item-search').focus());
  }

  function closeMovementModal() {
    if (movementPending) return;
    discardPendingReceipt();
    movementModal.hidden = true;
    document.body.style.overflow = itemModal.hidden ? '' : 'hidden';
  }

  async function exportPdfReport() {
    const products = activeItems();
    if (!products.length) {
      showToast('Cadastre um item antes de gerar o relatório.');
      return;
    }
    const ordered = [...products].sort((a, b) => categories.indexOf(a.category) - categories.indexOf(b.category)
      || String(a.size || '').localeCompare(String(b.size || ''), 'pt-BR', { numeric: true, sensitivity: 'base' }));
    const groupedRows = categories.map((category) => {
      const group = ordered.filter((item) => item.category === category);
      if (!group.length) return '';
      return `<tr class="category-row"><th colspan="6">${escapeHtml(categoryLabel(category))}</th></tr>${group.map((item) => {
        const status = stockStatus(item);
        return `<tr><td>${escapeHtml(itemName(item))}</td><td>${escapeHtml(item.size || '—')}</td><td>${escapeHtml(caLabel(item))}</td><td>${escapeHtml(supplierName(item))}</td><td class="number">${formatNumber(item.quantity)}</td><td>${escapeHtml(status.label)}</td></tr>`;
      }).join('')}`;
    }).join('');
    const totalPieces = ordered.reduce((sum, item) => sum + (Number(item.quantity) || 0), 0);
    const generatedAt = new Intl.DateTimeFormat('pt-BR', { dateStyle: 'long', timeStyle: 'short' }).format(new Date());
    const html = `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><title>Relatório de estoque - Grupo Real</title>
      <style>
        @page{size:A4;margin:15mm 14mm}*{box-sizing:border-box}body{margin:0;color:#202923;font:10pt Arial,sans-serif;-webkit-print-color-adjust:exact;print-color-adjust:exact}
        header{display:flex;align-items:center;gap:16px;padding-bottom:15px;border-bottom:2px solid #b82420}header img{width:64px;height:64px;object-fit:contain;border:1px solid #f0d5d3;border-radius:8px}
        .brand{font-size:10pt;font-weight:700;letter-spacing:2px;color:#b82420}.title{margin:5px 0 3px;font-size:20pt;line-height:1.15}.subtitle{margin:0;color:#68736c;font-size:9pt}
        .meta{margin:18px 0 14px;display:flex;justify-content:space-between;color:#68736c;font-size:9pt}.summary{display:flex;gap:10px;margin-bottom:16px}.summary div{flex:1;padding:10px 12px;background:#f5f6f3;border:1px solid #e7ebe6;border-radius:6px}.summary span{display:block;color:#68736c;font-size:8pt}.summary strong{display:block;margin-top:4px;font-size:15pt}
        table{width:100%;border-collapse:collapse;font-size:10pt}thead{display:table-header-group}th,td{padding:8px 7px;border-bottom:1px solid #e7ebe6;text-align:left}thead th{background:#f2f3f1;color:#68736c;font-size:8.5pt;letter-spacing:.5px}.category-row th{padding:9px 7px 6px;background:#faefee;color:#a62925;font-size:9pt}.number{text-align:right;font-variant-numeric:tabular-nums}td:last-child{white-space:nowrap}
        footer{margin-top:18px;padding-top:9px;border-top:1px solid #e7ebe6;color:#8b948e;font-size:8pt;display:flex;justify-content:space-between}
      </style></head><body><header><img src="{{GRUPO_REAL_LOGO}}" alt="Logotipo do Grupo Real"><div><div class="brand">GRUPO REAL</div><h1 class="title">Relatório de estoque de uniformes · ${escapeHtml(inventoryName())}</h1><p class="subtitle">Posição atual do estoque de uniformes e equipamentos.</p></div></header>
      <div class="meta"><span>Gerado em ${escapeHtml(generatedAt)}</span><span>Valores em peças</span></div>
      <section class="summary"><div><span>Itens cadastrados</span><strong>${formatNumber(ordered.length)}</strong></div><div><span>Total de peças disponíveis</span><strong>${formatNumber(totalPieces)}</strong></div><div><span>Categorias com itens</span><strong>${formatNumber(categories.filter((category) => ordered.some((item) => item.category === category)).length)}</strong></div></section>
      <table><thead><tr><th>ITEM</th><th>TAMANHO / NUMERAÇÃO</th><th>CA</th><th>FORNECEDOR</th><th class="number">SALDO</th><th>STATUS</th></tr></thead><tbody>${groupedRows}</tbody></table>
      <footer><span>Grupo Real · Controle de uniformes e equipamentos de proteção</span><span>Relatório gerado pelo sistema de estoque</span></footer></body></html>`;

    await saveReportHtml(html, `relatorio-estoque-${inventoryScope}-${today}.pdf`);
  }

  async function saveReportHtml(html, filename, printTarget = null) {
    try {
      if (window.grupoRealDesktop?.savePdf) {
        const result = await window.grupoRealDesktop.savePdf(html, filename);
        if (result?.canceled) return;
        showToast('Relatório em PDF salvo.');
      } else {
        const printWindow = printTarget || window.open('', '_blank');
        if (!printWindow) throw new Error('Permita a janela de impressão e tente novamente.');
        const logoUrl = new URL('assets/logo-empresa.jpeg', document.baseURI).href;
        printWindow.document.open();
        printWindow.document.write(html.replace('{{GRUPO_REAL_LOGO}}', escapeHtml(logoUrl)));
        printWindow.document.close();
        window.setTimeout(() => { printWindow.focus(); printWindow.print(); }, 500);
        showToast('Relatório aberto para salvar ou compartilhar em PDF.');
      }
    } catch (error) {
      showToast(error.message || 'Não foi possível salvar o relatório PDF.');
    }
  }

  async function handleRowAction(event) {
    const button = event.target.closest('button[data-action]');
    if (!button || button.disabled) return;
    const item = items.find((candidate) => candidate.id === button.dataset.id);
    if (!item) return;
    if (button.dataset.action === 'edit') openItemModal(item);
    if (button.dataset.action === 'restock') openMovementModal('entrada', item.id);
    if (button.dataset.action === 'delete') {
      const itemMovements = movements.filter((movement) => movement.itemId === item.id).length;
      const detail = `${formatNumber(item.quantity)} ${Number(item.quantity) === 1 ? 'peça' : 'peças'} e ${formatNumber(itemMovements)} ${itemMovements === 1 ? 'movimentação' : 'movimentações'}`;
      const message = `Excluir “${itemDescription(item)}” do estoque ${inventoryName()}?\n\nSerão removidos ${detail}. O histórico e as notas fiscais anexadas deste item também serão apagados. Essa ação não pode ser desfeita.`;
      if (window.confirm(message)) {
        const movementIds = new Set(movements.filter((movement) => movement.itemId === item.id).map((movement) => movement.id));
        const documentPaths = purchaseDocuments.filter((receipt) => receipt.item_id === item.id || movementIds.has(receipt.movement_id)).map((receipt) => receipt.object_path);
        try {
          await apiRequest(`/api/items/${encodeURIComponent(item.id)}`, { method: 'DELETE' });
          renderAll();
          let cleanupFailed = false;
          if (documentPaths.length) {
            try { const cleanup = await supabaseClient.storage.from(receiptBucket).remove(documentPaths); cleanupFailed = Boolean(cleanup.error); }
            catch { cleanupFailed = true; }
          }
          showToast(cleanupFailed ? 'Item excluído. Não foi possível remover os arquivos anexados do armazenamento.' : 'Item, histórico e anexos removidos do estoque.');
        } catch (error) {
          showToast(error.message);
        }
      }
    }
    if (button.dataset.action === 'archive' && Number(item.quantity) === 0 && window.confirm(`Arquivar “${itemDescription(item)}”? O histórico anterior será mantido.`)) {
      try {
        await apiRequest(`/api/items/${encodeURIComponent(item.id)}/archive`, { method: 'POST' });
        renderAll();
        showToast('Item arquivado. O histórico continua disponível.');
      } catch (error) {
        showToast(error.message);
      }
    }
  }

  $('#today').textContent = new Intl.DateTimeFormat('pt-BR', { weekday: 'short', day: '2-digit', month: 'short', year: 'numeric' }).format(new Date()).replace('.', '');
  applyTheme();
  $('#theme-toggle').addEventListener('click', () => {
    theme = theme === 'dark' ? 'light' : 'dark';
    applyTheme();
    try { localStorage.setItem(THEME_KEY, theme); } catch { /* A escolha continua aplicada até fechar a página. */ }
  });

  $('#server-status').addEventListener('click', async () => {
    if (window.location.protocol === 'file:') {
      downloadLegacyBackup();
      return;
    }
    try {
      await refreshServerState();
      showToast('Estoque sincronizado com o servidor central.');
    } catch {
      setConnectionStatus(false);
      showToast('Não foi possível conectar ao servidor. Verifique se ele está ligado e na mesma rede.');
    }
  });

  const importBackupButton = document.createElement('button');
  importBackupButton.className = 'button button-outline import-backup-button';
  importBackupButton.type = 'button';
  importBackupButton.textContent = 'Importar backup local';
  importBackupButton.hidden = true;
  const backupFileInput = document.createElement('input');
  backupFileInput.type = 'file';
  backupFileInput.accept = '.json,application/json';
  backupFileInput.hidden = true;
  const emptyActions = document.createElement('div');
  emptyActions.className = 'empty-actions';
  const catalogAddButton = $('#catalog-add');
  $('#catalog-empty').insertBefore(emptyActions, catalogAddButton);
  emptyActions.append(catalogAddButton, importBackupButton);
  $('#catalog-empty').append(backupFileInput);
  importBackupButton.addEventListener('click', () => backupFileInput.click());
  backupFileInput.addEventListener('change', async () => {
    const file = backupFileInput.files?.[0];
    backupFileInput.value = '';
    if (!file) return;
    if (items.length) {
      showToast('A importação só fica disponível quando o banco central está vazio.');
      return;
    }
    try {
      const data = JSON.parse(await file.text());
      if (!Array.isArray(data.items) || !Array.isArray(data.movements)) throw new Error('Esse arquivo não parece ser um backup válido do estoque.');
      await apiRequest('/api/bootstrap', { method: 'POST', body: JSON.stringify(data) });
      renderAll();
      showToast('Backup importado para o servidor central.');
    } catch (error) {
      showToast(error.message);
    }
  });

  $('#item-category').addEventListener('change', () => updateSizeOptions($('#item-category').value));
  $('#item-size').addEventListener('change', updateCustomSizeField);
  $('#history-date').value = today;
  $('#history-date').addEventListener('change', renderHistory);
  $('#history-today').addEventListener('click', () => { $('#history-date').value = today; renderHistory(); });
  document.querySelectorAll('[data-day-step]').forEach((button) => button.addEventListener('click', () => {
    const input = $('#history-date');
    const date = new Date(`${input.value || today}T12:00:00`);
    date.setDate(date.getDate() + Number(button.dataset.dayStep));
    const next = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
    if (next >= input.min && next <= today) {
      input.value = next;
      renderHistory();
    }
  }));
  $('#register-movement').addEventListener('click', () => openMovementModal('saida'));
  $('#register-restock').addEventListener('click', () => openMovementModal('entrada'));
  $('#history-movement').addEventListener('click', () => openMovementModal('saida'));
  $('#inventory-new-item').addEventListener('click', () => openItemModal());
  $('#open-modal').addEventListener('click', () => openItemModal());
  $('#catalog-add').addEventListener('click', () => openItemModal());
  $('#empty-add').addEventListener('click', () => openItemModal());
  $('#close-modal').addEventListener('click', closeItemModal);
  $('#cancel-modal').addEventListener('click', closeItemModal);
  $('#close-movement').addEventListener('click', closeMovementModal);
  $('#cancel-movement').addEventListener('click', closeMovementModal);
  $('#export-report-current').addEventListener('click', exportPdfReport);
  $('#catalog-export-report').addEventListener('click', exportPdfReport);
  document.querySelectorAll('.nav-link[data-view]').forEach((button) => button.addEventListener('click', () => setView(button.dataset.view)));
  $('#inventory-context-switch').addEventListener('click', () => setView(inventoryScope === 'dexco' ? 'dashboard' : 'dexco'));
  $('.brand').addEventListener('click', (event) => { event.preventDefault(); setView('dashboard'); });
  $('#search').addEventListener('input', renderCurrentStock);
  $('#catalog-search').addEventListener('input', renderCatalog);
  $('#catalog-category').addEventListener('change', () => {
    $('#catalog-size').value = 'todos';
    renderCatalog();
  });
  $('#catalog-size').addEventListener('change', renderCatalog);
  itemModal.addEventListener('click', (event) => { if (event.target === itemModal) closeItemModal(); });
  movementModal.addEventListener('click', (event) => { if (event.target === movementModal) closeMovementModal(); });
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && !$('#category-backdrop').hidden) closeCategoryModal();
    else if (event.key === 'Escape' && !$('#outgoing-backdrop').hidden) closeOutgoingReport();
    else if (event.key === 'Escape' && !$('#document-backdrop').hidden) closeDocumentPreview();
    else if (event.key === 'Escape' && !$('#late-document-backdrop').hidden) closeLateDocumentModal();
    else if (event.key === 'Escape' && !$('#supplier-backdrop').hidden) closeSupplierModal();
    else if (event.key === 'Escape' && !movementModal.hidden) closeMovementModal();
    else if (event.key === 'Escape' && !itemModal.hidden) closeItemModal();
  });

  $('#movement-category-filter').addEventListener('change', () => renderMovementItemOptions());
  $('#movement-item-search').addEventListener('input', () => renderMovementItemOptions(true));
  $('#movement-item').addEventListener('change', updateMovementItemHint);

  itemForm.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (itemPending || !itemForm.reportValidity()) return;
    const id = $('#item-id').value;
    const quantity = Number($('#item-quantity').value);
    const ca = requiresCa($('#item-category').value) ? $('#item-ca').value.trim() : (items.find(i => i.id === id)?.ca || '');
    if (requiresCa($('#item-category').value) && !/^[0-9]{1,20}$/.test(ca)) {
      $('#form-message').textContent = 'Informe o CA usando apenas números.';
      $('#form-message').hidden = false;
      return;
    }
    if (!Number.isInteger(quantity) || quantity < 0) {
      $('#form-message').textContent = 'Informe quantidades inteiras iguais ou maiores que zero.';
      $('#form-message').hidden = false;
      return;
    }
    const category = $('#item-category').value;
    const supplierId = $('#item-supplier').value || null;
    const minimum = id ? Number(items.find((candidate) => candidate.id === id)?.minimum || 0) : 0;
    const selectedSize = $('#item-size').value;
    const requiresSize = (categorySizes[category] || []).length > 0;
    const size = !requiresSize
      ? ''
      : selectedSize === customSizeValue
        ? $('#item-size-custom').value.trim()
        : selectedSize;
    if (requiresSize && !size) {
      $('#form-message').textContent = 'Selecione ou informe o tamanho / numeração do item.';
      $('#form-message').hidden = false;
      return;
    }
    const duplicate = activeItems().find((existing) => existing.id !== id && existing.category === category && (existing.supplier_id || null) === supplierId && String(existing.ca || '') === ca && String(existing.size || '').trim().toLocaleLowerCase('pt-BR') === size.toLocaleLowerCase('pt-BR'));
    const addToExistingDexco = inventoryScope === 'dexco' && !id && Boolean(duplicate);
    if (addToExistingDexco && quantity < 1) {
      $('#form-message').textContent = 'Informe a quantidade que deseja acrescentar ao item existente.';
      $('#form-message').hidden = false;
      return;
    }
    if (duplicate && !addToExistingDexco) {
      $('#form-message').textContent = `Já existe ${itemDescription(duplicate)}. Já existe um registro com essa categoria, tamanho, CA e fornecedor.`;
      $('#form-message').hidden = false;
      return;
    }
    if (!categories.includes(category)) return;
    let selectedDocument = null;
    try { if (!id) selectedDocument = selectedReceiptFile('item-document'); }
    catch (error) { $('#form-message').textContent = error.message; $('#form-message').hidden = false; return; }
    const lockedInputs = [...itemForm.querySelectorAll('input, select')].map((input) => [input, input.disabled]);
    lockedInputs.forEach(([input]) => { input.disabled = true; });
    const itemSave = $('#save-item');
    itemPending = true;
    itemSave.disabled = true;
    itemSave.textContent = selectedDocument ? 'Enviando nota fiscal...' : 'Salvando...';
    $('#close-modal').disabled = true;
    $('#cancel-modal').disabled = true;
    $('#remove-item-document').disabled = true;
    $('#item-new-category').disabled = true;
    $('#item-new-supplier').disabled = true;
    $('#form-message').hidden = true;
    try {
      const document = !id ? await prepareReceiptUpload(selectedDocument, initialAttachment) : null;
      initialAttachment.unknown = !id;
      await apiRequest(addToExistingDexco ? '/api/movements' : id ? '/api/items/' + encodeURIComponent(id) : '/api/items', {
        method: id ? 'PATCH' : 'POST',
        body: JSON.stringify(addToExistingDexco
          ? {itemId: duplicate.id, type: 'entrada', quantity, date: today, note: 'Quantidade adicionada pelo cadastro Dexco', requestId: initialAttachment.requestId, document}
          : { category, size, quantity, minimum, ca, supplierId, requestId: initialAttachment.requestId, document }),
      });
      initialAttachment.upload = null;
      initialAttachment.unknown = false;
      itemPending = false;
      renderAll();
      closeItemModal();
      showToast(addToExistingDexco ? 'Quantidade acrescentada ao estoque Dexco.' : id ? 'Dados do item atualizados.' : 'Item cadastrado com o recebimento inicial de hoje.');
    } catch (error) {
      if (error.code) initialAttachment.unknown = false;
      $('#form-message').textContent = initialAttachment.unknown ? 'Não foi possível confirmar o cadastro. Clique em Verificar cadastro para consultar a mesma operação sem duplicar o item.' : error.message;
      $('#form-message').hidden = false;
    } finally {
      itemPending = false;
      lockedInputs.forEach(([input, wasDisabled]) => { input.disabled = initialAttachment.unknown || wasDisabled; });
      $('#close-modal').disabled = false;
      $('#cancel-modal').disabled = false;
      $('#remove-item-document').disabled = initialAttachment.unknown;
      $('#item-new-category').disabled = initialAttachment.unknown;
      $('#item-new-supplier').disabled = initialAttachment.unknown;
      itemSave.disabled = false;
      itemSave.textContent = initialAttachment.unknown ? 'Verificar cadastro' : id ? 'Salvar alterações' : 'Cadastrar item';
    }
  });

  movementForm.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (movementPending || !movementForm.reportValidity()) return;
    const item = items.find((candidate) => candidate.id === $('#movement-item').value);
    const type = movementType;
    const quantity = Number($('#movement-quantity').value);
    const date = $('#movement-date').value;
    if (!item || !Number.isInteger(quantity) || quantity < 1) return;
    if (date < item.startDate || date > today) {
      $('#movement-message').textContent = `Escolha uma data entre ${formatDate(item.startDate)} e hoje.`;
      $('#movement-message').hidden = false;
      return;
    }
    const projected = balanceOn(item, date) + (type === 'entrada' ? quantity : -quantity);
    if (projected < 0) {
      $('#movement-message').textContent = `Saldo insuficiente nessa data. Disponível: ${formatNumber(balanceOn(item, date))} peças.`;
      $('#movement-message').hidden = false;
      return;
    }
    let selectedDocument = null;
    try { if (type === 'entrada') selectedDocument = selectedReceiptFile(); }
    catch (error) { $('#movement-message').textContent = error.message; $('#movement-message').hidden = false; return; }
    const submittedNote = $('#movement-note').value.trim();
    const lockedInputs = [...movementForm.querySelectorAll('input, select')].map((input) => [input, input.disabled]);
    lockedInputs.forEach(([input]) => { input.disabled = true; });
    $('#close-movement').disabled = true;
    $('#cancel-movement').disabled = true;
    $('#remove-movement-document').disabled = true;
    movementPending = true;
    $('#movement-message').hidden = true;
    const movementSubmit = $('#movement-form button[type="submit"]');
    movementSubmit.disabled = true;
    movementSubmit.textContent = selectedDocument ? 'Enviando nota fiscal...' : 'Salvando...';
    try {
      const document = type === 'entrada' ? await prepareReceiptUpload(selectedDocument) : null;
      movementSubmit.textContent = 'Salvando...';
      restockAttachment.unknown = type === 'entrada';
      await apiRequest('/api/movements', {
        method: 'POST',
        body: JSON.stringify({ itemId: item.id, type, quantity, date, note: submittedNote, requestId: restockAttachment.requestId, document }),
      });
      restockAttachment.upload = null;
      restockAttachment.unknown = false;
      movementPending = false;
      renderAll();
      $('#history-date').value = date;
      closeMovementModal();
      setView('history');
      renderHistory();
      showToast(`${type === 'entrada' ? 'Reposição' : 'Saída'} de ${formatNumber(quantity)} peças registrada em ${formatDate(date)}.`);
    } catch (error) {
      if (error.code) restockAttachment.unknown = false;
      $('#movement-message').textContent = restockAttachment.unknown ? 'Não foi possível confirmar o resultado. Clique em Verificar reposição para consultar a mesma operação sem duplicar a entrada. Confira o histórico antes de iniciar outra reposição.' : error.message;
      $('#movement-message').hidden = false;
    } finally {
      movementPending = false;
      lockedInputs.forEach(([input, wasDisabled]) => { input.disabled = restockAttachment.unknown || wasDisabled; });
      $('#close-movement').disabled = false;
      $('#cancel-movement').disabled = false;
      $('#remove-movement-document').disabled = restockAttachment.unknown;
      movementSubmit.textContent = restockAttachment.unknown ? 'Verificar reposição' : type === 'entrada' ? 'Confirmar reposição' : 'Registrar saída';
      movementSubmit.disabled = false;
    }
  });

  body.addEventListener('click', handleRowAction);
  catalogBody.addEventListener('click', handleRowAction);

  $('#movement-date').value = today;

  async function initializeServerConnection() {
    try {
      const state = await apiRequest('/api/state');
      if (!state.items.length && (legacyItems.length || legacyMovements.length)) {
        await apiRequest('/api/bootstrap', { method: 'POST', body: JSON.stringify({ items: legacyItems, movements: legacyMovements }) });
      }
      try {
        localStorage.removeItem(ITEMS_KEY);
        localStorage.removeItem(MOVEMENTS_KEY);
      } catch { /* O Supabase continua sendo a fonte oficial dos dados. */ }
      renderAll();
    } catch (error) {
      setConnectionStatus(false);
      renderAll();
      showToast(`Não foi possível abrir o estoque Supabase: ${error.message}`);
    }
  }

  
  function closeCategoryModal() {
    if ($('#category-save').disabled) return;
    $('#category-backdrop').hidden = true;
    document.body.style.overflow = 'hidden';
    $('#item-new-category').focus();
  }
  $('#item-new-category').addEventListener('click', () => {
    $('#category-form').reset(); $('#category-requires-ca').checked = true;
    $('#category-message').hidden = true; $('#category-backdrop').hidden = false;
    $('#category-name').focus();
  });
  $('#category-close').addEventListener('click', closeCategoryModal);
  $('#category-cancel').addEventListener('click', closeCategoryModal);
  $('#category-backdrop').addEventListener('click', e => { if (e.target === e.currentTarget) closeCategoryModal(); });
  $('#category-form').addEventListener('submit', async e => {
    e.preventDefault();
    const button = $('#category-save');
    if (button.disabled || !$('#category-form').reportValidity()) return;
    const name = $('#category-name').value.trim();
    const sizes = [...new Set($('#category-sizes').value.split(',').map(s => s.trim()).filter(Boolean))];
    if (sizes.length > 30 || sizes.some(s => s.length > 20)) { $('#category-message').textContent = 'Use até 30 tamanhos, com até 20 caracteres cada.'; $('#category-message').hidden = false; return; }
    const controls = [...$('#category-form').querySelectorAll('input,button')];
    controls.forEach(c => c.disabled = true);
    try {
      const state = await apiRequest('/api/categories', {method:'POST',body:JSON.stringify({name,sizes,requiresCa:$('#category-requires-ca').checked})});
      const saved = state.categories.find(c => normalizeSearchText(c.name) === normalizeSearchText(name));
      const select = $('#item-category');
      select.innerHTML = '<option value="">Selecione uma categoria</option>' + currentCategories.map(c => '<option value="' + escapeHtml(c) + '">' + escapeHtml(c) + '</option>').join('');
      select.value = saved.name; updateSizeOptions(saved.name);
      renderAll();
      controls.forEach(c => c.disabled = false); closeCategoryModal(); showToast('Categoria cadastrada e disponível para todos os computadores.');
    } catch(error) { $('#category-message').textContent = error.message; $('#category-message').hidden = false; }
    finally { controls.forEach(c => c.disabled = false); }
  });


  document.addEventListener('keydown', e => {
    if (e.key !== 'Tab') return;
    const modal = !$('#category-backdrop').hidden ? $('#category-backdrop') : !$('#outgoing-backdrop').hidden ? $('#outgoing-backdrop') : null;
    if (!modal) return;
    const controls = [...modal.querySelectorAll('button,input,select,[tabindex="0"]')].filter(c => !c.disabled && c.getClientRects().length);
    const first = controls[0], last = controls.at(-1);
    if (e.shiftKey && (document.activeElement === first || !modal.contains(document.activeElement))) {e.preventDefault();last?.focus();}
    else if (!e.shiftKey && (document.activeElement === last || !modal.contains(document.activeElement))) {e.preventDefault();first?.focus();}
  });
  function outgoingReportEntries() {
    const start = $('#outgoing-start').value;
    const end = $('#outgoing-end').value;
    return movements.filter(m => m.type === 'saida' && (!start || m.date >= start) && (!end || m.date <= end))
      .sort((a,b) => a.date.localeCompare(b.date) || String(a.recordedAt || '').localeCompare(String(b.recordedAt || '')) || String(a.id).localeCompare(String(b.id)));
  }
  function updateOutgoingSummary() {
    const entries = outgoingReportEntries();
    $('#outgoing-summary').textContent = inventoryName() + ' · ' + formatNumber(entries.length) + ' saídas registradas · ' + formatNumber(entries.reduce((n,m) => n + Number(m.quantity),0)) + ' peças retiradas';
  }
  function closeOutgoingReport() {
    if ($('#outgoing-save').disabled) return;
    $('#outgoing-backdrop').hidden = true;
    document.body.style.overflow = '';
    $('#open-outgoing-report').focus();
  }
  $('#open-outgoing-report').addEventListener('click', () => {
    if (inventoryScope === 'dexco') return;
    $('#outgoing-message').hidden = true;
    $('#outgoing-start').max = today;
    $('#outgoing-end').max = today;
    updateOutgoingSummary();
    $('#outgoing-backdrop').hidden = false;
    document.body.style.overflow = 'hidden';
    $('#outgoing-start').focus();
  });
  $('#outgoing-close').addEventListener('click', closeOutgoingReport);
  $('#outgoing-cancel').addEventListener('click', closeOutgoingReport);
  $('#outgoing-backdrop').addEventListener('click', e => {if(e.target === e.currentTarget) closeOutgoingReport();});
  $('#outgoing-start').addEventListener('change', updateOutgoingSummary);
  $('#outgoing-end').addEventListener('change', updateOutgoingSummary);
  $('#outgoing-form').addEventListener('submit', async e => {
    e.preventDefault();
    const button = $('#outgoing-save');
    if (button.disabled || !e.currentTarget.reportValidity()) return;
    const start = $('#outgoing-start').value, end = $('#outgoing-end').value;
    $('#outgoing-message').hidden = true;
    if (start && end && start > end) {
      $('#outgoing-message').textContent = 'A data inicial deve ser anterior ou igual à data final.';
      $('#outgoing-message').hidden = false; return;
    }
    const printTarget = window.grupoRealDesktop?.savePdf ? null : window.open('', '_blank');
    button.disabled = true;
    $('#outgoing-start').disabled = true; $('#outgoing-end').disabled = true;
    try {
      await refreshServerState();
      const entries = outgoingReportEntries();
      updateOutgoingSummary();
      if (!entries.length) throw new Error('Não há saídas registradas nesse período.');
      const total = entries.reduce((n,m) => n + Number(m.quantity),0);
      const period = start && end ? formatDate(start) + ' a ' + formatDate(end) : start ? 'Desde ' + formatDate(start) : end ? 'Até ' + formatDate(end) : 'Todo o histórico';
      const rows = entries.map(m => {
        const item = items.find(i => i.id === m.itemId);
        return '<tr><td>' + escapeHtml(new Date(m.date + 'T12:00:00').toLocaleDateString('pt-BR')) + '</td><td>' + escapeHtml(item ? itemName(item) : 'Item não encontrado') + '</td><td>' + escapeHtml(item?.size || '—') + '</td><td>' + escapeHtml(item ? caLabel(item) : '—') + '</td><td>' + escapeHtml(item ? supplierName(item) : '—') + '</td><td class="number">' + formatNumber(m.quantity) + '</td><td>' + escapeHtml(m.note || '—') + '</td></tr>';
      }).join('');
      const html = `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><title>Relatório de saídas — ${escapeHtml(inventoryName())}</title><style>
        @page{size:A4 landscape;margin:14mm}*{box-sizing:border-box}body{font:10pt Arial,sans-serif;color:#202923;margin:0;-webkit-print-color-adjust:exact;print-color-adjust:exact}
        header{display:flex;align-items:center;gap:16px;border-bottom:2px solid #b82420;padding-bottom:14px}header img{width:60px;height:60px;object-fit:contain}h1{font-size:21pt;margin:4px 0}.brand{color:#b82420;font-weight:bold;letter-spacing:2px}.subtitle{margin:0;color:#59665e}
        .meta{margin:16px 0;line-height:1.6}.summary{padding:12px;background:#f5f6f3;border:1px solid #ddd;margin-bottom:16px}
        table{border-collapse:collapse;width:100%;table-layout:fixed;font-size:9pt}th,td{padding:9px 6px;text-align:left;border-bottom:1px solid #ddd;overflow-wrap:anywhere;vertical-align:top}th{background:#f3f3f3;font-size:8pt}thead{display:table-header-group}tr{break-inside:avoid}.number{text-align:right}footer{margin-top:18px;color:#68736c;font-size:8pt}
      </style></head><body><header><img src="{{GRUPO_REAL_LOGO}}" alt="Grupo Real"><div><div class="brand">GRUPO REAL</div><h1>Relatório de saídas · ${escapeHtml(inventoryName())}</h1><p class="subtitle">Estoque de uniformes e equipamentos</p></div></header>
      <div class="meta"><strong>Período:</strong> ${escapeHtml(period)}<br>Gerado em ${escapeHtml(new Intl.DateTimeFormat('pt-BR',{dateStyle:'long',timeStyle:'short'}).format(new Date()))}</div>
      <div class="summary"><strong>${formatNumber(total)} peças retiradas</strong> · ${formatNumber(entries.length)} saídas registradas · ${formatNumber(new Set(entries.map(m=>m.itemId)).size)} itens diferentes</div>
      <table><colgroup><col style="width:10%"><col style="width:20%"><col style="width:8%"><col style="width:10%"><col style="width:17%"><col style="width:10%"><col style="width:25%"></colgroup><thead><tr><th>DATA DA SAÍDA</th><th>ITEM</th><th>TAMANHO</th><th>CA</th><th>FORNECEDOR</th><th class="number">QUANTIDADE RETIRADA</th><th>OBSERVAÇÃO</th></tr></thead><tbody>${rows}</tbody></table><footer>Grupo Real · Somente saídas já registradas no sistema. Quantidades em peças.</footer></body></html>`;
      await saveReportHtml(html, 'relatorio-saidas-' + inventoryScope + '-' + today + '.pdf', printTarget);
    } catch(error) {
      printTarget?.close(); $('#outgoing-message').textContent = error.message; $('#outgoing-message').hidden = false;
    } finally {
      button.disabled = false; $('#outgoing-start').disabled = false; $('#outgoing-end').disabled = false;
    }
  });


  function supplierName(item) {
    return suppliers.find((supplier) => supplier.id === item.supplier_id)?.name || 'Não informado';
  }

  function renderSupplierOptions(selected = $('#item-supplier').value) {
    const select = $('#item-supplier');
    select.innerHTML = '<option value="">Não informado</option>' + suppliers.map((supplier) => '<option value="' + escapeHtml(supplier.id) + '">' + escapeHtml(supplier.name) + '</option>').join('');
    select.value = suppliers.some((supplier) => supplier.id === selected) ? selected : '';
  }

  function renderSuppliers() {
    const query = normalizeSearchText($('#supplier-search').value.trim());
    const visible = suppliers.filter((supplier) => normalizeSearchText([supplier.name,supplier.address,supplier.contact_name,supplier.contact].join(' ')).includes(query));
    $('#suppliers-body').innerHTML = visible.map((supplier) => {
      const count = activeItems().filter((item) => item.supplier_id === supplier.id).length;
      return '<tr><td class="supplier-name">' + escapeHtml(supplier.name) + '</td><td>' + escapeHtml(supplier.address || 'Não informado') + '</td><td>' + escapeHtml(supplier.contact_name || 'Não informado') + '</td><td>' + escapeHtml(supplier.contact || 'Não informado') + '</td><td>' + formatNumber(count) + '</td><td><div class="row-actions"><button class="button button-outline" type="button" data-supplier-edit="' + escapeHtml(supplier.id) + '">Editar</button><button class="button button-outline" type="button" data-supplier-delete="' + escapeHtml(supplier.id) + '">Excluir</button></div></td></tr>';
    }).join('');
    $('#suppliers-empty').hidden = visible.length > 0;
    $('#suppliers-table').hidden = !visible.length;
    $('#suppliers-empty').textContent = suppliers.length ? 'Nenhum fornecedor encontrado para essa busca.' : 'Cadastre o nome de quem fornece os equipamentos para a empresa.';
  }

  function openSupplierModal(supplier) {
    $('#supplier-form').reset();
    $('#supplier-id').value = supplier?.id || '';
    $('#supplier-name').value = supplier?.name || '';
    $('#supplier-address').value = supplier?.address || '';
    $('#supplier-contact-name').value = supplier?.contact_name || '';
    $('#supplier-contact').value = supplier?.contact || '';
    $('#supplier-title').textContent = supplier ? 'Editar fornecedor' : 'Cadastrar fornecedor';
    $('#supplier-message').hidden = true;
    $('#supplier-backdrop').hidden = false;
    document.body.style.overflow = 'hidden';
    requestAnimationFrame(() => $('#supplier-name').focus());
  }

  function closeSupplierModal() {
    $('#supplier-backdrop').hidden = true;
    document.body.style.overflow = itemModal.hidden && movementModal.hidden ? '' : 'hidden';
    (itemModal.hidden ? $('#new-supplier') : $('#item-new-supplier')).focus();
  }

  $('#new-supplier').addEventListener('click', () => openSupplierModal());
  $('#item-new-supplier').addEventListener('click', () => openSupplierModal());
  $('#close-supplier').addEventListener('click', closeSupplierModal);
  $('#cancel-supplier').addEventListener('click', closeSupplierModal);
  $('#supplier-search').addEventListener('input', renderSuppliers);
  $('#supplier-backdrop').addEventListener('click', (event) => { if (event.target === $('#supplier-backdrop')) closeSupplierModal(); });
  $('#supplier-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    if ($('#supplier-save').disabled) return;
    if (!$('#supplier-form').reportValidity()) return;
    const id = $('#supplier-id').value;
    const name = $('#supplier-name').value.trim();
    const submit = $('#supplier-save');
    submit.disabled = true;
    try {
      if (!name) throw new Error('Informe o nome do fornecedor.');
      const state = await apiRequest(id ? '/api/suppliers/' + encodeURIComponent(id) : '/api/suppliers', { method: id ? 'PATCH' : 'POST', body: JSON.stringify({ name, address: $('#supplier-address').value.trim(), contactName: $('#supplier-contact-name').value.trim(), contact: $('#supplier-contact').value.trim() }) });
      const saved = state.suppliers.find((supplier) => normalizeSearchText(supplier.name) === normalizeSearchText(name));
      renderAll();
      if (!itemModal.hidden && saved) renderSupplierOptions(saved.id);
      closeSupplierModal();
      showToast(id ? 'Fornecedor atualizado.' : 'Fornecedor cadastrado.');
    } catch (error) {
      $('#supplier-message').textContent = error.message;
      $('#supplier-message').hidden = false;
    } finally { submit.disabled = false; }
  });
  $('#suppliers-body').addEventListener('click', async (event) => {
    const edit = event.target.closest('[data-supplier-edit]');
    const remove = event.target.closest('[data-supplier-delete]');
    if (edit) openSupplierModal(suppliers.find((supplier) => supplier.id === edit.dataset.supplierEdit));
    if (!remove) return;
    const supplier = suppliers.find((entry) => entry.id === remove.dataset.supplierDelete);
    if (!supplier || !window.confirm('Excluir o fornecedor “' + supplier.name + '”?')) return;
    remove.disabled = true;
    try {
      await apiRequest('/api/suppliers/' + encodeURIComponent(supplier.id), { method: 'DELETE' });
      renderAll();
      showToast('Fornecedor excluído.');
    } catch (error) { showToast(error.message); }
    finally { remove.disabled = false; }
  });

  
  const receiptBucket = 'stock-purchase-documents';
  const receiptTypes = { 'application/pdf': 'pdf', 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' };
  const restockAttachment = { requestId: '', upload: null, unknown: false };
  let documentPreviewToken = 0;

  function selectedReceiptFile(inputId = 'movement-document') {
    const file = $('#' + inputId).files[0];
    if (!file) return null;
    if (!receiptTypes[file.type] || file.size < 1 || file.size > 10 * 1024 * 1024 || file.name.length > 200) throw new Error('Escolha um PDF, JPG, PNG ou WebP de até 10 MB e com nome de até 200 caracteres.');
    return file;
  }

  function showSelectedReceipt() {
    try {
      const file = selectedReceiptFile();
      $('#movement-message').hidden = true;
      $('#movement-document-name').textContent = file ? file.name + ' · ' + (file.size / 1024 / 1024).toFixed(2) + ' MB' : 'Nenhuma nota anexada';
      $('#remove-movement-document').hidden = !file;
    } catch (error) {
      $('#movement-document').value = '';
      $('#movement-document-name').textContent = 'Nenhuma nota anexada';
      $('#remove-movement-document').hidden = true;
      $('#movement-message').textContent = error.message;
      $('#movement-message').hidden = false;
    }
  }

  async function discardPendingReceipt(context = restockAttachment) {
    const pending = context.upload;
    context.upload = null;
    if (pending && !context.unknown) {
      try { await supabaseClient.storage.from(receiptBucket).remove([pending.path]); } catch { /* O envio pode ser retomado sem apagar documentos já vinculados. */ }
    }
  }

  async function prepareReceiptUpload(file, context = restockAttachment) {
    if (!file) { await discardPendingReceipt(context); return null; }
    const key = file.name + ':' + file.size + ':' + file.lastModified;
    if (!context.upload || context.upload.key !== key) {
      await discardPendingReceipt(context);
      context.upload = { key, path: 'receipts/' + crypto.randomUUID() + '.' + receiptTypes[file.type], name: file.name, type: file.type, size: file.size, uploaded: false };
    }
    if (!context.upload.uploaded) {
      const { error } = await supabaseClient.storage.from(receiptBucket).upload(context.upload.path, file, { contentType: file.type, upsert: false });
      if (error && String(error.statusCode) !== '409') throw new Error('Não foi possível enviar a nota fiscal: ' + error.message);
      context.upload.uploaded = true;
    }
    return context.upload;
  }

  $('#movement-document').addEventListener('change', showSelectedReceipt);
  $('#remove-movement-document').addEventListener('click', () => {
    if (movementPending || restockAttachment.unknown) return;
    $('#movement-document').value = '';
    showSelectedReceipt();
    discardPendingReceipt();
  });

  function closeDocumentPreview() {
    documentPreviewToken++;
    $('#document-backdrop').hidden = true;
    $('#document-pdf').src = 'about:blank';
    $('#document-image').removeAttribute('src');
    $('#document-open').removeAttribute('href');
    $('#document-download').removeAttribute('href');
    document.body.style.overflow = '';
    const origin = receiptListItemId ? [...document.querySelectorAll('[data-item-receipts="' + receiptListItemId + '"]')].find((button) => button.getClientRects().length) : document.querySelector('[data-receipt-id="' + $('#document-backdrop').dataset.receiptId + '"]');
    origin?.focus();
    receiptListItemId = '';
    $('#document-receipt-list').hidden = true;
    delete $('#document-backdrop').dataset.receiptId;
  }

  async function openDocumentPreview(id, itemId = '') {
    receiptListItemId = itemId;
    $('#document-receipt-list').hidden = true;
    $('#document-all-receipts').hidden = !itemId || documentsForItem(itemId).length < 2;
    const receipt = purchaseDocuments.find((entry) => entry.id === id);
    if (!receipt) return showToast('Nota fiscal não encontrada. Sincronize o estoque e tente novamente.');
    const token = ++documentPreviewToken;
    $('#document-backdrop').dataset.receiptId = id;
    $('#document-title').textContent = receipt.file_name;
    $('#document-message').textContent = 'Carregando nota fiscal...';
    $('#document-message').hidden = false;
    $('#document-pdf').hidden = true;
    $('#document-image').hidden = true;
    $('#document-actions').hidden = true;
    $('#document-backdrop').hidden = false;
    document.body.style.overflow = 'hidden';
    $('#close-document').focus();
    try {
      const store = supabaseClient.storage.from(receiptBucket);
      const [preview, download] = await Promise.all([store.createSignedUrl(receipt.object_path, 600), store.createSignedUrl(receipt.object_path, 600, { download: receipt.file_name })]);
      if (token !== documentPreviewToken) return;
      if (preview.error || download.error) throw new Error(preview.error?.message || download.error?.message);
      if (!preview.data?.signedUrl || !download.data?.signedUrl) throw new Error('O armazenamento não retornou o endereço do documento.');
      $('#document-open').href = preview.data.signedUrl;
      $('#document-download').href = download.data.signedUrl;
      $('#document-actions').hidden = false;
      if (receipt.mime_type === 'application/pdf') {
        $('#document-pdf').src = preview.data.signedUrl;
        $('#document-pdf').hidden = false;
      } else {
        $('#document-image').src = preview.data.signedUrl;
        $('#document-image').alt = receipt.file_name;
        $('#document-image').hidden = false;
      }
      $('#document-message').hidden = true;
    } catch (error) {
      if (token !== documentPreviewToken) return;
      $('#document-message').textContent = 'Não foi possível abrir a nota fiscal. Verifique a conexão e tente novamente. ' + error.message;
    }
  }
  $('#close-document').addEventListener('click', closeDocumentPreview);
  $('#document-backdrop').addEventListener('click', (event) => { if (event.target === $('#document-backdrop')) closeDocumentPreview(); });
  movementHistoryBody.addEventListener('click', (event) => {
    const button = event.target.closest('[data-receipt-id]');
    if (button) openDocumentPreview(button.dataset.receiptId);
    const attach = event.target.closest('[data-attach-target]');
    if (attach) openLateDocumentModal(attach.dataset.attachType, attach.dataset.attachTarget);
  });

  
  let itemPending = false;
  let lateDocumentPending = false;
  const initialAttachment = { requestId: '', upload: null, unknown: false };
  const lateAttachment = { requestId: '', upload: null, unknown: false, targetType: '', targetId: '' };

  function showAttachmentSelection(inputId, nameId, removeId, errorId) {
    try {
      const file = selectedReceiptFile(inputId);
      $('#' + nameId).textContent = file ? file.name + ' · ' + (file.size / 1024 / 1024).toFixed(2) + ' MB' : 'Nenhuma nota anexada';
      $('#' + removeId).hidden = !file;
      $('#' + errorId).hidden = true;
    } catch (error) {
      $('#' + inputId).value = '';
      $('#' + nameId).textContent = 'Nenhuma nota anexada';
      $('#' + removeId).hidden = true;
      $('#' + errorId).textContent = error.message;
      $('#' + errorId).hidden = false;
    }
  }
  $('#item-document').addEventListener('change', () => showAttachmentSelection('item-document', 'item-document-name', 'remove-item-document', 'form-message'));
  $('#remove-item-document').addEventListener('click', () => {
    if (itemPending || initialAttachment.unknown) return;
    $('#item-document').value = '';
    showAttachmentSelection('item-document', 'item-document-name', 'remove-item-document', 'form-message');
    discardPendingReceipt(initialAttachment);
  });
  $('#late-document').addEventListener('change', () => showAttachmentSelection('late-document', 'late-document-name', 'remove-late-document', 'late-document-message'));
  $('#remove-late-document').addEventListener('click', () => {
    if (lateDocumentPending || lateAttachment.unknown) return;
    $('#late-document').value = '';
    showAttachmentSelection('late-document', 'late-document-name', 'remove-late-document', 'late-document-message');
    discardPendingReceipt(lateAttachment);
  });

  function openLateDocumentModal(targetType, targetId) {
    if (lateDocumentPending) return;
    const movement = targetType === 'movement' ? movements.find((entry) => entry.id === targetId && entry.type === 'entrada') : null;
    const item = items.find((entry) => entry.id === (targetType === 'initial' ? targetId : movement?.itemId));
    if (!item || (targetType !== 'initial' && !movement)) return showToast('Recebimento não encontrado. Sincronize o estoque.');
    Object.assign(lateAttachment, { requestId: crypto.randomUUID(), upload: null, unknown: false, targetType, targetId });
    $('#late-document-form').reset();
    $('#late-document').disabled = false;
    $('#remove-late-document').disabled = false;
    $('#late-document-save').disabled = false;
    $('#late-document-save').textContent = 'Salvar nota fiscal';
    $('#late-document-context').textContent = itemDescription(item) + ' · ' + (targetType === 'initial' ? 'Cadastro inicial em ' + formatDate(item.startDate) : 'Reposição em ' + formatDate(movement.date));
    showAttachmentSelection('late-document', 'late-document-name', 'remove-late-document', 'late-document-message');
    $('#late-document-backdrop').hidden = false;
    document.body.style.overflow = 'hidden';
    $('#late-document').focus();
  }

  function closeLateDocumentModal() {
    if (lateDocumentPending) return;
    discardPendingReceipt(lateAttachment);
    $('#late-document-backdrop').hidden = true;
    document.body.style.overflow = '';
    $('#history-date').focus();
  }
  $('#close-late-document').addEventListener('click', closeLateDocumentModal);
  $('#cancel-late-document').addEventListener('click', closeLateDocumentModal);
  $('#late-document-backdrop').addEventListener('click', (event) => { if (event.target === $('#late-document-backdrop')) closeLateDocumentModal(); });
  $('#late-document-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    if (lateDocumentPending || !$('#late-document-form').reportValidity()) return;
    let file;
    try { file = selectedReceiptFile('late-document'); if (!file) throw new Error('Selecione a nota fiscal.'); }
    catch (error) { $('#late-document-message').textContent = error.message; $('#late-document-message').hidden = false; return; }
    lateDocumentPending = true;
    $('#late-document').disabled = true;
    $('#remove-late-document').disabled = true;
    $('#late-document-save').disabled = true;
    $('#close-late-document').disabled = true;
    $('#cancel-late-document').disabled = true;
    $('#late-document-save').textContent = 'Enviando nota fiscal...';
    $('#late-document-message').hidden = true;
    try {
      const document = await prepareReceiptUpload(file, lateAttachment);
      lateAttachment.unknown = true;
      const state = await apiRequest('/api/purchase-documents', { method: 'POST', body: JSON.stringify({ requestId: lateAttachment.requestId, targetType: lateAttachment.targetType, targetId: lateAttachment.targetId, document }) });
      const saved = state.purchaseDocuments.find((entry) => entry.object_path === document.path);
      lateAttachment.upload = null;
      lateAttachment.unknown = false;
      lateDocumentPending = false;
      renderAll();
      closeLateDocumentModal();
      showToast('Nota fiscal anexada ao recebimento.');
      if (saved) openDocumentPreview(saved.id);
    } catch (error) {
      if (error.code) lateAttachment.unknown = false;
      $('#late-document-message').textContent = lateAttachment.unknown ? 'Não foi possível confirmar. Clique em Verificar anexo para consultar a mesma operação.' : error.message;
      $('#late-document-message').hidden = false;
    } finally {
      lateDocumentPending = false;
      $('#late-document').disabled = lateAttachment.unknown;
      $('#remove-late-document').disabled = lateAttachment.unknown;
      $('#late-document-save').disabled = false;
      $('#close-late-document').disabled = false;
      $('#cancel-late-document').disabled = false;
      $('#late-document-save').textContent = lateAttachment.unknown ? 'Verificar anexo' : 'Salvar nota fiscal';
    }
  });

  
  let receiptListItemId = '';
  function documentsForItem(itemId) {
    const receiptMovements = new Map(movements.filter((movement) => movement.itemId === itemId && movement.type === 'entrada').map((movement) => [movement.id, movement]));
    const item = items.find((entry) => entry.id === itemId);
    return purchaseDocuments.filter((receipt) => receipt.object_path && (receipt.item_id === itemId || receiptMovements.has(receipt.movement_id)))
      .map((receipt) => ({ ...receipt, receivedDate: receipt.item_id === itemId ? item?.startDate : receiptMovements.get(receipt.movement_id)?.date, sourceLabel: receipt.item_id === itemId ? 'Cadastro inicial' : 'Reposição' }))
      .sort((a, b) => String(b.receivedDate).localeCompare(String(a.receivedDate)) || String(b.created_at || '').localeCompare(String(a.created_at || '')));
  }
  function itemReceiptCell(item) {
    const count = documentsForItem(item.id).length;
    return count ? '<button type="button" class="button button-outline item-receipt-button" data-item-receipts="' + escapeHtml(item.id) + '" aria-label="Ver notas fiscais de ' + escapeHtml(itemDescription(item)) + '">' + (count === 1 ? 'Ver nota fiscal' : 'Ver notas (' + count + ')') + '</button>' : '<span class="unspecified">Sem nota</span>';
  }
  function openItemReceipts(itemId) {
    const item = items.find((entry) => entry.id === itemId);
    const receipts = documentsForItem(itemId);
    if (!item || !receipts.length) return showToast('Nenhuma nota fiscal anexada a este item.');
    receiptListItemId = itemId;
    if (receipts.length === 1) return openDocumentPreview(receipts[0].id, itemId);
    documentPreviewToken++;
    delete $('#document-backdrop').dataset.receiptId;
    $('#document-title').textContent = 'Notas fiscais · ' + itemDescription(item);
    $('#document-message').hidden = true;
    $('#document-pdf').hidden = true;
    $('#document-pdf').src = 'about:blank';
    $('#document-image').hidden = true;
    $('#document-image').removeAttribute('src');
    $('#document-actions').hidden = true;
    $('#document-receipt-list').innerHTML = '<p class="receipt-list-intro">Escolha a nota do recebimento que deseja consultar.</p>' + receipts.map((receipt) => '<button type="button" class="receipt-choice" data-select-receipt="' + escapeHtml(receipt.id) + '"><span><strong>' + escapeHtml(receipt.sourceLabel) + (receipt.receivedDate ? ' · ' + escapeHtml(formatDate(receipt.receivedDate)) : '') + '</strong><small>' + escapeHtml(receipt.file_name) + '</small></span><span class="receipt-choice-action">Abrir nota →</span></button>').join('');
    $('#document-receipt-list').hidden = false;
    $('#document-backdrop').hidden = false;
    document.body.style.overflow = 'hidden';
    $('#close-document').focus();
  }
  function handleItemReceiptClick(event) {
    const button = event.target.closest('[data-item-receipts]');
    if (button) openItemReceipts(button.dataset.itemReceipts);
  }
  body.addEventListener('click', handleItemReceiptClick);
  catalogBody.addEventListener('click', handleItemReceiptClick);
  $('#document-receipt-list').addEventListener('click', (event) => {
    const button = event.target.closest('[data-select-receipt]');
    if (button) openDocumentPreview(button.dataset.selectReceipt, receiptListItemId);
  });
  $('#document-all-receipts').addEventListener('click', () => openItemReceipts(receiptListItemId));

  const appShell = $('#app-shell');
  const startupLoader = $('#startup-loader');
  const accessGate = $('#access-gate');
  const accessForm = $('#access-form');
  const accessPassword = $('#access-password');
  const accessError = $('#access-error');
  const accessSubmit = $('#access-submit');
  accessForm.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (!accessForm.reportValidity()) return;
    accessSubmit.disabled = true;
    accessSubmit.textContent = 'Verificando...';
    accessError.hidden = true;
    accessError.textContent = 'Senha incorreta. Tente novamente.';
    accessPassword.removeAttribute('aria-invalid');
    try {
      const allowed = await window.grupoRealDesktop?.checkAccess?.(accessPassword.value);
      if (!allowed) {
        accessError.hidden = false;
        accessPassword.setAttribute('aria-invalid', 'true');
        accessPassword.select();
        return;
      }
      accessPassword.value = '';
      accessGate.hidden = true;
      appShell.hidden = false;
      Promise.all([
        initializeServerConnection(),
        new Promise((resolve) => window.setTimeout(resolve, 450)),
      ]).finally(() => {
        appShell.inert = false;
        appShell.setAttribute('aria-busy', 'false');
        startupLoader.classList.add('is-hidden');
        window.setTimeout(() => { startupLoader.hidden = true; }, 260);
        window.setInterval(() => {
          if (switchingInventory || document.hidden || !itemModal.hidden || !movementModal.hidden || !$('#category-backdrop').hidden || !$('#outgoing-backdrop').hidden || !$('#supplier-backdrop').hidden || !$('#document-backdrop').hidden || !$('#late-document-backdrop').hidden) return;
          refreshServerState().catch(() => setConnectionStatus(false));
        }, 3000);
      });
    } catch {
      accessError.textContent = 'Não foi possível verificar a senha. Feche e abra o software novamente.';
      accessError.hidden = false;
    } finally {
      accessSubmit.disabled = false;
      accessSubmit.textContent = 'Acessar o software';
    }
  });
  accessPassword.focus();
})();
