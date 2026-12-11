(function () {
  'use strict';

  const MAX_ITEMS = 40;
  let state = { user: null, items: [], channel: null, pollTimer: null, snapshot: new Map() };

  const storageKey = userId => `oms_notifications_${userId || 'guest'}`;
  const readItems = userId => {
    try {
      const value = JSON.parse(localStorage.getItem(storageKey(userId)) || '[]');
      return Array.isArray(value) ? value.slice(0, MAX_ITEMS) : [];
    } catch (error) { return []; }
  };
  const writeItems = () => {
    if (state.user?.id) localStorage.setItem(storageKey(state.user.id), JSON.stringify(state.items.slice(0, MAX_ITEMS)));
  };
  const isForUser = payload => {
    const user = state.user;
    if (!user || user.role === 'admin') return Boolean(user);
    if (window.Storage?.can?.('view_all_orders')) return true;
    return [payload?.marketer_id, payload?.catalog_referrer_id, payload?.owner_id].some(id => String(id || '') === String(user.id));
  };
  const orderKey = order => String(order?.dbId || order?.id || '');
  const isForStoredOrder = order => {
    const user = state.user;
    if (!user || user.role === 'admin' || window.Storage?.can?.('view_all_orders')) return Boolean(user);
    return [order?.marketerId, order?.catalogReferrerId, order?.ownerId].some(id => String(id || '') === String(user.id));
  };
  const orderLabel = payload => payload?.legacy_id || (payload?.order_no ? `ORD-${String(payload.order_no).padStart(4, '0')}` : 'الأوردر الجديد');
  const customerLabel = payload => payload?.client_name ? `العميل ${payload.client_name}` : 'عميل جديد';
  const statusNames = { new: 'جديد', pending: 'جديد', processing: 'تحت التنفيذ', shipped: 'تم الشحن', completed: 'مكتمل', returned: 'مرتجع', cancelled: 'ملغي' };
  const typeIcon = type => ({ order: '📦', status: '🔄', payment: '💳', invite: '🔗', system: '✨' }[type] || '🔔');

  function add(item) {
    if (!state.user) return;
    const id = item.id || `${item.type}-${item.orderId || 'system'}-${item.createdAt || Date.now()}`;
    if (state.items.some(existing => existing.id === id)) return;
    state.items.unshift({
      id,
      type: item.type || 'system',
      title: item.title || 'تحديث جديد',
      body: item.body || '',
      orderId: item.orderId || '',
      createdAt: item.createdAt || new Date().toISOString(),
      unread: true
    });
    state.items = state.items.slice(0, MAX_ITEMS);
    writeItems();
    render();
    if (item.toast !== false && window.showToast) showToast(item.title || 'وصلك تحديث جديد', 'success');
  }

  function handleOrder(payload, eventType) {
    const next = payload?.new || {};
    const previous = payload?.old || {};
    if (!isForUser(next)) return;
    const orderId = next.id || next.legacy_id || '';
    if (eventType === 'INSERT') {
      const fromInvite = next.catalog_request_id || next.order_source === 'catalog' || next.catalog_referrer_id;
      add({
        id: `order-${orderId}-created`,
        type: fromInvite ? 'invite' : 'order',
        orderId,
        title: fromInvite ? 'طلب جديد من رابط الدعوة' : 'أوردر جديد وصل',
        body: `${customerLabel(next)} أرسل ${orderLabel(next)}${next.quantity ? ` · ${next.quantity} دستة` : ''}`
      });
      return;
    }
    if (eventType !== 'UPDATE') return;
    const paymentChanged = next.payment_status && next.payment_status !== previous.payment_status;
    const paid = ['paid', 'confirmed', 'success', 'completed'].includes(String(next.payment_status || '').toLowerCase());
    if (paymentChanged && paid) {
      add({ id: `payment-${orderId}-${next.payment_status}`, type: 'payment', orderId, title: 'تم دفع الأوردر', body: `${orderLabel(next)} · ${customerLabel(next)} أكد الدفع` });
    }
    if (next.status && next.status !== previous.status) {
      add({ id: `status-${orderId}-${next.status}-${next.updated_at || Date.now()}`, type: 'status', orderId, title: 'تم تحديث حالة الأوردر', body: `${orderLabel(next)} أصبح: ${statusNames[next.status] || next.status}` });
    }
  }

  function handleInvite(payload) {
    const next = payload?.new || {};
    if (!isForUser(next)) return;
    add({ id: `invite-visit-${next.id || Date.now()}`, type: 'invite', title: 'زائر جديد تابع رابط الدعوة', body: `${next.client_name ? `العميل ${next.client_name} فتح الكتالوج` : 'تم فتح رابط الدعوة الخاص بك'}` });
  }

  function handleStoredOrder(order, previous) {
    if (!order || !isForStoredOrder(order)) return;
    const id = orderKey(order);
    if (!id) return;
    if (!previous) {
      const fromInvite = order.orderSource === 'catalog' || order.catalogReferrerId;
      add({
        id: `order-${id}-created`,
        type: fromInvite ? 'invite' : 'order',
        orderId: id,
        title: fromInvite ? 'طلب جديد من رابط الدعوة' : 'أوردر جديد وصل',
        body: `${order.clientName ? `العميل ${order.clientName}` : 'عميل جديد'} أرسل ${order.id || 'أوردر جديد'}${order.quantity ? ` · ${order.quantity} دستة` : ''}`
      });
      return;
    }
    if (order.status && order.status !== previous.status) {
      add({
        id: `status-${id}-${order.status}-${order.updatedAt || Date.now()}`,
        type: 'status',
        orderId: id,
        title: 'تم تحديث حالة الأوردر',
        body: `${order.id || 'الأوردر'} أصبح: ${statusNames[order.status] || order.status}`
      });
    }
  }

  async function pollOrders() {
    if (!state.user || !window.Storage?.refresh || !window.Storage?.getOrders) return;
    const before = state.snapshot;
    try {
      await window.Storage.refresh();
      if (!state.user) return;
      const next = new Map((window.Storage.getOrders() || []).map(order => [orderKey(order), order]));
      next.forEach((order, id) => handleStoredOrder(order, before.get(id) || null));
      state.snapshot = next;
    } catch (error) {
      console.warn('Notification refresh failed', error);
    }
  }

  function render() {
    const list = document.getElementById('notification-list');
    const counter = document.getElementById('notification-count');
    if (!list || !counter) return;
    const unread = state.items.filter(item => item.unread).length;
    counter.textContent = unread > 99 ? '99+' : String(unread);
    counter.classList.toggle('hidden', unread === 0);
    list.innerHTML = state.items.length ? state.items.map(item => `<button class="notification-item ${item.unread ? 'unread' : ''}" data-notification-id="${escapeAttr(item.id)}"><span class="notification-item-icon">${typeIcon(item.type)}</span><span class="notification-item-content"><strong>${escapeHTML(item.title)}</strong><p>${escapeHTML(item.body)}</p><small>${typeof formatDate === 'function' ? formatDate(item.createdAt) : item.createdAt}</small></span></button>`).join('') : '<div class="notification-empty"><span>🔕</span>لا توجد إشعارات جديدة</div>';
    list.querySelectorAll('[data-notification-id]').forEach(button => {
      button.onclick = () => {
        const item = state.items.find(entry => entry.id === button.dataset.notificationId);
        if (item) { item.unread = false; writeItems(); render(); }
      };
    });
  }

  function stop() {
    if (state.channel && window.supabaseClient) window.supabaseClient.removeChannel(state.channel);
    state.channel = null;
    state.user = null;
    state.items = [];
    if (state.pollTimer) clearInterval(state.pollTimer);
    state.pollTimer = null;
    state.snapshot = new Map();
    render();
  }

  function start(user) {
    stop();
    if (!user) return;
    state.user = user;
    state.items = readItems(user.id);
    state.snapshot = new Map((window.Storage?.getOrders?.() || []).map(order => [orderKey(order), order]));
    render();
    // بديل آمن للبث المباشر: يعيد تحميل الـ views المسموح بها فقط، لذلك
    // تعمل الإشعارات حتى لو لم يكن جدول orders متاحًا مباشرة عبر Realtime.
    state.pollTimer = setInterval(pollOrders, 12000);
    const client = window.supabaseClient;
    if (!client?.channel) return;
    state.channel = client.channel(`oms-notifications-${user.id}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'orders' }, payload => handleOrder(payload, 'INSERT'))
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'orders' }, payload => handleOrder(payload, 'UPDATE'))
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'catalog_order_requests' }, handleInvite)
      .subscribe(status => {
        if (status !== 'SUBSCRIBED') console.warn('Notifications realtime status:', status);
      });
  }

  function markAllRead() {
    state.items.forEach(item => { item.unread = false; });
    writeItems();
    render();
  }

  window.addEventListener('storage', event => {
    if (state.user && event.key === storageKey(state.user.id)) {
      state.items = readItems(state.user.id);
      render();
    }
  });

  window.NotificationsApp = { start, stop, add, markAllRead, render };
})();
