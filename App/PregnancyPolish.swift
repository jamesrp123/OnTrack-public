import Foundation

// iPhone layout for the offline pregnancy timeline page: a sticky jump bar with today's week and day,
// tighter cards and larger tap targets. Grandma's wheel (#wheelPanel) is deliberately left exactly as it is.
enum PregnancyPolish {
    static let script = #"""
    (() => {
      if (document.getElementById("ontrack-polish")) return;
      const wrap = document.querySelector(".wrap");
      const header = wrap && wrap.querySelector(":scope > header");
      if (!wrap || !header) return;

      const style = document.createElement("style");
      style.id = "ontrack-polish";
      style.textContent = `
        html { -webkit-text-size-adjust: 100%; }
        body { -webkit-tap-highlight-color: transparent; }
        #ontrack-jump {
          order: -1; position: sticky; top: 0; z-index: 30;
          margin: 0 calc(-1 * max(16px, env(safe-area-inset-left, 0px)));
          padding: 8px max(16px, env(safe-area-inset-left, 0px));
          display: flex; gap: 8px; overflow-x: auto; scrollbar-width: none;
          background: color-mix(in srgb, var(--bg) 82%, transparent);
          -webkit-backdrop-filter: saturate(1.6) blur(16px); backdrop-filter: saturate(1.6) blur(16px);
          border-bottom: 1px solid var(--line);
        }
        #ontrack-jump::-webkit-scrollbar { display: none; }
        #ontrack-jump a {
          flex: 0 0 auto; padding: 7px 13px; border-radius: 999px; text-decoration: none;
          font-size: 13px; font-weight: 600; line-height: 1.2; color: var(--fg);
          background: var(--accent-soft); border: 1px solid transparent;
        }
        #ontrack-jump .ga {
          flex: 0 0 auto; padding: 7px 11px; border-radius: 999px; font-size: 13px; font-weight: 700;
          line-height: 1.2; background: var(--accent); color: var(--accent-fg); font-variant-numeric: tabular-nums;
        }
        #ontrack-jump a.on { border-color: var(--accent); background: transparent; }
        .wrap > section.panel.ot-off { display: none !important; }
        .wrap > header .sub, .wrap > header .eyebrow { display: none; }
        .wrap > header h1 { display: none; }
        .wrap > header { padding-block: 0; font-size: 12px; }
        #ontrack-twins { padding: 0; border: 0; background: none; }
        #ontrack-twins summary { cursor: pointer; font-weight: 600; list-style: none; padding: 10px 12px; border-radius: 12px;
          background: color-mix(in srgb, #f59e0b 16%, transparent); border-left: 4px solid #f59e0b; }
        #ontrack-twins summary::-webkit-details-marker { display: none; }
        #ontrack-twins p { margin: 8px 4px 0; font-size: 14px; opacity: .85; }
        @media (max-width: 520px) {
          .wrap { gap: 16px; padding-block: 12px 48px; }
          .wrap > header h1 { font-size: 30px; }
          .panel:not(#wheelPanel) { padding: 18px 16px; border-radius: 18px; gap: 14px; }
          .panel:not(#wheelPanel) .checks li { grid-template-columns: 26px 1fr; gap: 10px; padding: 3px 0; }
          .panel:not(#wheelPanel) .checks input { width: 22px; height: 22px; margin-top: 1px; }
          .panel:not(#wheelPanel) button { min-height: 36px; }
          .panel:not(#wheelPanel) .field input,
          .panel:not(#wheelPanel) .field select { min-height: 44px; font-size: 16px; }
          .panel:not(#wheelPanel) .stats { gap: 10px 14px; }
        }
      `;
      document.head.append(style);

      // Tabs instead of one long page: each chip shows its own cards and hides the rest.
      // Grandma's wheel is only shown or hidden as a whole; nothing inside it changes.
      const tabs = [
        ["today", "Today", ["nowh"]],
        ["wheel", "Wheel", ["wh"]],
        ["plan", "To do", ["todo", "mh"]],
        ["notes", "Notes", ["oh", "qh"]],
        ["more", "More", ["sh", "chg"]],
      ];
      const panelsOf = new Map();
      const placed = new Set();
      for (const [key, , ids] of tabs) {
        const list = ids.map(id => document.getElementById(id)?.closest("section.panel")).filter(Boolean);
        list.forEach(p => placed.add(p));
        panelsOf.set(key, list);
      }
      // Any card this list does not name stays with Today.
      for (const p of wrap.querySelectorAll(":scope > section.panel")) if (!placed.has(p)) panelsOf.get("today").push(p);

      const nav = document.createElement("nav");
      nav.id = "ontrack-jump";
      nav.setAttribute("aria-label", "Sections");
      nav.setAttribute("role", "tablist");
      const ga = document.getElementById("ga");
      const age = document.createElement("span");
      age.className = "ga";
      const showAge = () => { age.textContent = ga && ga.textContent.trim() ? ga.textContent.trim() : ""; age.hidden = !age.textContent; };
      showAge();
      if (ga) new MutationObserver(showAge).observe(ga, { childList: true, characterData: true, subtree: true });
      nav.append(age);
      const buttons = new Map();
      const all = [...panelsOf.values()].flat();
      const select = (key, scroll) => {
        for (const p of all) p.classList.add("ot-off");
        for (const p of panelsOf.get(key) || []) p.classList.remove("ot-off");
        for (const [k, b] of buttons) { b.classList.toggle("on", k === key); b.setAttribute("aria-selected", k === key); }
        try { localStorage.setItem("ontrack-tab", key); } catch (e) {}
        if (scroll) window.scrollTo({ top: 0 });
      };
      for (const [key, label] of tabs) {
        if (!(panelsOf.get(key) || []).length) continue;
        const b = document.createElement("a");
        b.href = "#";
        b.textContent = label;
        b.setAttribute("role", "tab");
        b.addEventListener("click", event => { event.preventDefault(); select(key, true); });
        buttons.set(key, b);
        nav.append(b);
      }
      header.after(nav);
      let start = "today";
      try { start = localStorage.getItem("ontrack-tab") || "today"; } catch (e) {}
      select(buttons.has(start) ? start : "today", false);

      // Hide "Timeline history" while it has nothing in it.
      const history = document.getElementById("changePanel");
      const log = document.getElementById("log");
      if (history && log) {
        const toggle = () => { history.style.display = log.textContent.trim() ? "" : "none"; };
        toggle();
        new MutationObserver(toggle).observe(log, { childList: true, characterData: true, subtree: true });
      }
    })();
    """#

    /// Twins card: a one-line summary, then the detail lines shown on tap.
    static func twinNote(_ family: FamilyPregnancy?) -> [String]? {
        guard let family, family.twins, let due = FamilyPregnancy.date(family.due) else { return nil }
        let window = DeliveryWindow.twins(family.chorionicity)
        let date = { (day: Int) in Day.add(day - 280, to: due).formatted(.dateTime.month(.abbreviated).day()) }
        let when = window.start == window.end ? "around \(date(window.start))"
            : "\(date(window.start)) to \(date(window.end))"
        let summary = window.start == window.end
            ? "Twins: expect them around \(date(window.start)) (\(window.short))"
            : "Twins: planned \(when) (\(window.short))"
        var lines = [summary, window.note + " For you, that is " + when + "."]
        if family.chorionicity == nil {
            lines.append("Set the placentas under Due date and visits once the early scan shows them, for the planned window.")
        }
        lines.append("The 40-week due date (\(due.formatted(.dateTime.month(.abbreviated).day().year()))) still sets the week and day.")
        return lines
    }

    /// A tap-to-open twins line at the top of the Today cards. Grandma's wheel is untouched.
    static func twinScript(_ lines: [String]) -> String {
        let json = (try? String(data: JSONEncoder().encode(lines), encoding: .utf8)) ?? "[]"
        return """
        (() => {
          if (document.getElementById("ontrack-twins")) return;
          const lines = \(json);
          const today = document.getElementById("nowh")?.closest("section.panel");
          const header = document.querySelector(".wrap > header");
          if (!lines.length || (!today && !header)) return;
          const card = document.createElement("details");
          card.id = "ontrack-twins";
          const summary = document.createElement("summary");
          summary.textContent = lines[0] + "  ›";
          card.append(summary);
          for (const line of lines.slice(1)) {
            const p = document.createElement("p");
            p.textContent = line;
            card.append(p);
          }
          const heading = today && today.querySelector("h2");
          if (heading) heading.after(card);
          else if (today) today.prepend(card);
          else (document.getElementById("ontrack-jump") || header).after(card);
        })();
        """
    }
}
