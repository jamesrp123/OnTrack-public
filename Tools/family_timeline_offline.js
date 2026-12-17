// Replaces the hosted startup inside the exported timeline's existing script.
renderTimeline();
(async function openOnTrackTimeline() {
  const bridge = window.webkit.messageHandlers.familyTimeline;
  const imported = JSON.parse(document.getElementById("ontrack-seed").textContent);
  const edits = await bridge.postMessage({ operation: "read" });
  const records = Object.assign(Object.create(null), imported, edits);
  const rows = (collection) => Object.entries(records)
    .filter(([key, value]) => key.startsWith(collection + "/") && value !== null)
    .map(([key, value]) => ({ ...value, id: key.slice(collection.length + 1) }));

  function refresh(collection) {
    if (collection === "entries") {
      entries = rows("entries");
      renderEntries();
    } else if (collection === "checks") {
      checkboxes.forEach(cb => setChecked(cb, !!records["checks/" + cb.id]?.done));
    } else if (collection === "shared") {
      const dates = records["shared/settings"];
      settings = { lmp: dates.lmp, cycle: dates.cycle };
      lastWritten = settings.lmp + "|" + settings.cycle;
      if (document.activeElement !== lmpEl) lmpEl.value = settings.lmp;
      if (document.activeElement !== cycleEl) cycleEl.value = settings.cycle;
      design = Object.assign({}, DESIGN0, records["shared/design"]);
      applyDesign();
      renderTimeline();
    }
  }

  async function write(key, value) {
    await bridge.postMessage({ operation: "write", key, value });
    records[key] = value;
    refresh(key.split("/")[0]);
    setSync("live", "Saved on this iPhone");
  }

  function record(key) {
    return {
      set: value => write(key, value),
      update: fields => write(key, { ...records[key], ...fields }),
      delete: () => write(key, null)
    };
  }

  db = {
    doc: record,
    collection: name => ({
      doc: id => record(name + "/" + id),
      add: value => write(name + "/" + crypto.randomUUID(), value)
    })
  };
  canWrite = true;
  applyWriteMode();
  refresh("shared");
  refresh("entries");
  refresh("checks");
  renderAsks(rows("asks"));
  renderLog(rows("log"));
  $("designBox").hidden = false;
  setSync("live", "Saved on this iPhone");
})().catch(() => {
  $("addBtn").hidden = true;
  lmpEl.disabled = cycleEl.disabled = true;
  checkboxes.forEach(cb => { cb.disabled = true; });
  setSync("off", "Couldn’t open the saved timeline data. Close and reopen the timeline.");
});
