"use strict";

class Timestamp {
  constructor(seconds, nanoseconds = 0) { this.seconds = seconds; this.nanoseconds = nanoseconds; }
  static fromMillis(ms) { return new Timestamp(Math.floor(ms / 1000), (ms % 1000) * 1e6); }
  static now() { return Timestamp.fromMillis(Date.now()); }
  toMillis() { return this.seconds * 1000 + this.nanoseconds / 1e6; }
  toDate() { return new Date(this.toMillis()); }
}
const removed = Symbol("removed");
function createFirestore() {
  const records = new Map();
  const reads = [];
  const snapshot = (ref) => ({ id: ref.id, ref, exists: records.has(ref.path), data: () => records.get(ref.path) });
  const valueOf = (v) => v instanceof Timestamp ? v.toMillis() : v;
  function doc(path) {
    return {
      path, id: path.split("/").at(-1),
      collection: (name) => collection(`${path}/${name}`),
      get: async () => snapshot(doc(path)),
      create: async (value) => { if (records.has(path)) throw new Error("exists"); records.set(path, { ...value }); },
      set: async (value, options) => records.set(path, { ...(options?.merge ? records.get(path) : {}), ...value }),
      update: async (value) => {
        if (!records.has(path)) throw new Error("missing");
        const next = { ...records.get(path), ...value };
        for (const key of Object.keys(next)) if (next[key] === removed) delete next[key];
        records.set(path, next);
      },
      delete: async () => records.delete(path),
    };
  }
  function collection(path, group = false, filters = [], ordering = [], maximum = Infinity, after = null) {
    const query = {
      doc: (id) => doc(`${path}/${id}`),
      where: (field, op, value) => collection(path, group, [...filters, [field, op, value]], ordering, maximum, after),
      orderBy: (field, direction = "asc") => collection(path, group, filters, [...ordering, [field, direction]], maximum, after),
      limit: (n) => collection(path, group, filters, ordering, n, after),
      startAfter: (...values) => collection(path, group, filters, ordering, maximum, values),
      get: async () => {
        reads.push({ path, maximum, filters });
        const compare = (a, b) => {
          for (let i = 0; i < ordering.length; i++) {
            const direction = ordering[i][1] === "desc" ? -1 : 1;
            if (valueOf(a[i]) < valueOf(b[i])) return -direction;
            if (valueOf(a[i]) > valueOf(b[i])) return direction;
          }
          return 0;
        };
        const sortValues = (snap) => ordering.map(([field]) => field === "__name__" ? snap.id : snap.data()[field]);
        let docs = [...records.keys()].filter((key) => group ? key.split("/").at(-2) === path : key.startsWith(`${path}/`) && key.split("/").length === path.split("/").length + 1)
          .map((key) => snapshot(doc(key)))
          .filter((snap) => filters.every(([field, op, value]) => op === "==" && snap.data()[field] === value));
        if (ordering.length) docs.sort((a, b) => compare(sortValues(a), sortValues(b)));
        if (after) docs = docs.filter((snap) => compare(sortValues(snap), after) > 0);
        docs = docs.slice(0, maximum);
        return { docs, empty: docs.length === 0 };
      },
    };
    return query;
  }
  const db = {
    collection, collectionGroup: (name) => collection(name, true),
    getAll: (...refs) => Promise.all(refs.map((ref) => ref.get())),
    runTransaction: async (fn) => {
      const writes = [];
      const tx = { get: (ref) => ref.get() };
      for (const method of ["create", "set", "update", "delete"]) {
        tx[method] = (ref, ...args) => writes.push(() => ref[method](...args));
      }
      const result = await fn(tx);
      for (const write of writes) await write();
      return result;
    },
    batch: () => {
      const refs = [];
      return { delete: (ref) => refs.push(ref), commit: () => Promise.all(refs.map((ref) => ref.delete())) };
    },
    recursiveDelete: async (ref) => {
      for (const key of records.keys()) if (key === ref.path || key.startsWith(`${ref.path}/`)) records.delete(key);
    },
  };
  return { db, records, reads, Timestamp, FieldValue: { delete: () => removed, serverTimestamp: Timestamp.now } };
}
module.exports = { createFirestore, Timestamp };
