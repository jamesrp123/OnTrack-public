// Week-specific milestones from NHS Best Start in Life. Typical lengths: Robinson CRL curve at day 0 for weeks 5 to 13
// (matching Gestation.lengthToday), NHS figures otherwise; the size comparison changes daily.
// https://www.nhs.uk/best-start-in-life/pregnancy/week-by-week-guide-to-pregnancy/
enum PregnancyDevelopment {
    static let script: String = #"""
    (() => {
      const age = document.getElementById("ga");
      const stats = age?.closest(".stats");
      if (!stats || document.getElementById("ontrack-development")) return;
      // One comparison per day: index 0 is week 4 (Gestation.dailySizes, shared with Today and the widgets).
      const comparisons = \#(Gestation.dailySizesJSON);
      const weeks = [
        ["2 mm", "The amniotic sac surrounds the embryo, and the yolk sac supplies early nourishment."],
        ["2 mm", "The brain and spinal cord are taking shape, and early blood vessels are forming."],
        ["5 mm", "Small arm and leg buds are emerging, and the early heart is developing."],
        ["10 mm", "The brain is growing rapidly. Eyelids and the beginnings of the hands are taking shape."],
        ["16 mm", "The arms and legs are lengthening, and the head is beginning to straighten."],
        ["24 mm", "The face is taking shape. The hands and feet are developing as the major organs grow."],
        ["33 mm", "Small spontaneous movements begin as the jaw, ears and upper lip take shape."],
        ["44 mm", "The fingers and toes are separating, and tiny nails are appearing."],
        ["5.6 cm", "The skeleton is starting to harden into bone, and muscles continue to develop."],
        ["7 cm", "Movements are becoming more coordinated, and the sucking reflex is developing."],
        ["8.5 cm", "The kidneys are producing urine, and the baby is beginning to swallow amniotic fluid."],
        ["10.1 cm", "Fine hair called lanugo is growing on the skin as eyebrows and eyelashes develop."],
        ["11.6 cm", "Developing nerves and muscles allow the baby to move the limbs and close the hands into fists."],
        ["12 cm", "The eyes can move behind closed lids, and fingernails are growing."],
        ["14.2 cm", "Hearing and touch are developing alongside the sucking and swallowing reflexes."],
        ["15.3 cm", "Permanent tooth buds are forming behind the developing baby teeth."],
        ["25.6 cm", "A waxy coating called vernix helps protect the skin in the amniotic fluid."],
        ["26.7 cm", "Fine hair covers the body, and the baby now typically weighs more than the placenta."],
        ["27.8 cm", "The developing lungs make practice breathing movements, and taste buds are forming."],
        ["28.9 cm", "The arms and legs are more in proportion with the body, and kicks are growing stronger."],
        ["30 cm", "The body is well proportioned. The lungs still have substantial maturing to do."],
        ["34.6 cm", "The baby may startle at a loud sound or hiccup. Urine supplies much of the amniotic fluid."],
        ["35.6 cm", "The eyelids are beginning to open, and blinking will follow."],
        ["36.6 cm", "Fat is filling out the folds of the skin as the lungs continue to mature."],
        ["37.6 cm", "The heart rate is usually slower than in early pregnancy and varies with activity."],
        ["38.6 cm", "Organs continue to mature, and the baby is building up fat under the skin."],
        ["39.9 cm", "The eyes are beginning to focus, although vision continues to develop after birth."],
        ["41.1 cm", "The baby practices sucking and is becoming familiar with voices heard through the womb."],
        ["42.4 cm", "Weight gain and fat storage are major parts of growth over the coming weeks."],
        ["43.7 cm", "The bones are hardening. The skull bones remain flexible for birth."],
        ["45 cm", "The growing baby often rests curled up with the legs drawn toward the chest."],
        ["46.2 cm", "Fat stores are increasing and will help the baby stay warm after birth."],
        ["47.4 cm", "Sucking and digestion are maturing in preparation for feeding after birth."],
        ["48.6 cm", "The baby practices facial movements such as frowning and smiling."],
        ["49.8 cm", "Most of the fine body hair has shed, and the first stool, meconium, is collecting in the bowel."],
        ["50.7 cm", "The skin barrier is maturing and will help regulate temperature after birth."],
        ["51.2 cm", "At full term, the baby usually rests curled up and continues its familiar pattern of movement."],
        ["3–4 kg", "At late term, the baby has accumulated fat stores. As vernix wears away, the skin may become dry or peel."]
      ];
      const block = document.createElement("div");
      block.id = "ontrack-development";
      block.className = "stat";
      block.style.marginTop = "1.25rem";
      const label = document.createElement("span");
      label.className = "k";
      const size = document.createElement("strong");
      size.style.display = "block";
      const detail = document.createElement("span");
      detail.className = "n";
      block.append(label, size, detail);
      const comparison = document.createElement("div");
      comparison.className = "stat";
      const comparisonLabel = document.createElement("span");
      comparisonLabel.className = "k";
      comparisonLabel.textContent = "Baby size comparison";
      const comparisonValue = document.createElement("strong");
      comparisonValue.style.display = "block";
      const comparisonNote = document.createElement("span");
      comparisonNote.className = "n";
      comparisonNote.textContent = "Typical for today · changes daily";
      comparison.append(comparisonLabel, comparisonValue, comparisonNote);
      stats.append(comparison);
      stats.after(block);
      function refresh() {
        const match = /^(\d+)w([0-6])d$/.exec(age.textContent.trim());
        block.style.display = match ? "" : "none";
        const object = match && (comparisons[Number(match[1]) - 4] || [])[Number(match[2])];
        comparison.style.display = object ? "" : "none";
        comparisonValue.textContent = object ? "About the size of " + object : "";
        if (!match) return;
        const week = Number(match[1]);
        label.textContent = "Typical development · " + match[0];
        const row = weeks[week - 4];
        if (row) {
          const measure = week === 41 ? " in weight" : week >= 20 ? " head to heel" : week >= 7 ? " head to bottom" : " long";
          size.textContent = "About " + row[0] + measure;
          detail.textContent = row[1];
        } else {
          size.textContent = "";
          detail.textContent = week < 2 ? "Pregnancy dating begins before conception." :
            week < 4 ? "Around conception and implantation, the developing cells are microscopic." :
            "Beyond 41 weeks, individual size varies. The latest ultrasound provides a more personal estimate.";
        }
      }
      refresh();
      new MutationObserver(refresh).observe(age, { childList: true, characterData: true, subtree: true });
    })();
    """#
}
