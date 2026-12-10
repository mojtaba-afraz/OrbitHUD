"use strict";

// User-defined display order for the widget, the tray and the provider tabs.
// Mirrors the ordering helpers of the macOS UsageViewModel.

const { PROVIDER_ORDER } = require("./providers/types");

const ACCOUNTS_SECTION_ID = "accounts";

function dedupe(list) {
  const seen = new Set();
  const out = [];
  for (const id of list || []) {
    if (typeof id !== "string" || seen.has(id)) continue;
    seen.add(id);
    out.push(id);
  }
  return out;
}

/** Valid ids only, no duplicates, every known section present (missing ones appended). */
function normalizeSectionOrder(order, providerOrder = PROVIDER_ORDER) {
  const known = [ACCOUNTS_SECTION_ID, ...providerOrder];
  const kept = dedupe(order).filter((id) => known.includes(id));
  for (const id of known) if (!kept.includes(id)) kept.push(id);
  return kept;
}

function providerOrderFromSections(sectionOrder) {
  return normalizeSectionOrder(sectionOrder).filter((id) => id !== ACCOUNTS_SECTION_ID);
}

/**
 * Applies a reorder of the visible subset to the full list: the visible ids take
 * the slots the visible ids held before, so hidden ids keep their positions.
 */
function reorderVisible(full, visibleNewOrder) {
  const base = dedupe(full);
  const moved = dedupe(visibleNewOrder);
  const movedSet = new Set(moved);
  for (const id of moved) if (!base.includes(id)) base.push(id);
  const queue = [...moved];
  return base.map((id) => (movedSet.has(id) ? queue.shift() : id));
}

/** Sorts items by an id list; ids not in the list keep data order at the end. */
function orderBy(items, order, idFn = (x) => x.id) {
  const rank = new Map((order || []).map((id, i) => [id, i]));
  return (items || [])
    .map((item, index) => ({ item, index }))
    .sort((a, b) => {
      const ra = rank.has(idFn(a.item)) ? rank.get(idFn(a.item)) : Infinity;
      const rb = rank.has(idFn(b.item)) ? rank.get(idFn(b.item)) : Infinity;
      if (ra !== rb) return ra - rb;
      return a.index - b.index;
    })
    .map((x) => x.item);
}

/** Groups in provider (section) order, then the user's group order inside each provider. */
function orderGroups(groups, sectionOrder, groupOrder) {
  const providers = providerOrderFromSections(sectionOrder);
  const byGroup = orderBy(groups, groupOrder);
  return orderBy(byGroup, providers, (g) => g.providerId || "antigravity");
}

/** Pill / ring items follow the same order; inside a group the window rank stays fixed. */
function orderRingItems(items, groups, sectionOrder, groupOrder) {
  const groupRank = new Map(
    orderGroups(groups, sectionOrder, groupOrder).map((g, i) => [g.id, i])
  );
  return (items || [])
    .map((item, index) => ({ item, index }))
    .sort((a, b) => {
      const ra = groupRank.has(a.item.groupId) ? groupRank.get(a.item.groupId) : Infinity;
      const rb = groupRank.has(b.item.groupId) ? groupRank.get(b.item.groupId) : Infinity;
      if (ra !== rb) return ra - rb;
      return a.index - b.index;
    })
    .map((x) => x.item);
}

module.exports = {
  ACCOUNTS_SECTION_ID,
  normalizeSectionOrder,
  providerOrderFromSections,
  reorderVisible,
  orderBy,
  orderGroups,
  orderRingItems,
};
