import Foundation
import CoreGraphics

// PDF cleanup: hyphen joins, page furniture, citation markers and the References stop.
let pdf = """
Beta blockers reduce mortal-
ity in HFrEF.12,13 Doses of 1.5 mg and 25 mg stay.
e1043
Downloaded from http://ahajournals.org by guest
SGLT2 inhibitors are recommended [4–6], e.g., dapagliflozin.
References
1. Should not be read.
"""
let cleaned = ReadAloudText.cleanPDF(pdf)
precondition(cleaned.contains("mortality in HFrEF."), cleaned)
precondition(!cleaned.contains("12,13"), cleaned)
precondition(cleaned.contains("1.5 mg") && cleaned.contains("25 mg"), cleaned)
precondition(!cleaned.contains("e1043") && !cleaned.contains("Downloaded"), cleaned)
precondition(cleaned.contains("SGLT2 inhibitors are recommended, for example, dapagliflozin."), cleaned)
precondition(!cleaned.contains("Should not be read"), cleaned)

// HTML: from one anchor to the next, scripts and footnotes removed, entities decoded.
let html = """
<html><body><nav>menu</nav><div class="entry-content">
<h2 id="Intro">Intro</h2><p>Skip this.</p>
<h2><span id="Shock_basics">Shock basics</span></h2>
<p>MAP &ge; 65 mm&nbsp;Hg is the usual target<sup>3</sup>.</p><script>var x = 1;</script>
<ul><li>Norepinephrine first</li><li>Add vasopressin</li></ul>
<h2 id="Next_part">Next part</h2><p>Not this.</p>
</div></body></html>
"""
let web = ReadAloudText.fromHTML(html, fragment: "Shock_basics", stopFragment: "Next_part")
precondition(web.hasPrefix("Shock basics."), web)
precondition(web.contains("MAP greater than or equal to 65 mm Hg is the usual target."), web)
precondition(web.contains("Norepinephrine first.") && web.contains("Add vasopressin."), web)
precondition(!web.contains("Skip this") && !web.contains("Not this") && !web.contains("var x"), web)

// IBCC (Partner): ibanchor sections with `id ="…"` spacing and &amp; in ids, PubMed-ID citations,
// emoji links and bullet markers, and the closing Questions & discussion and References blocks.
let ibcc = """
<article><div class="entry-content"><section id="top" class="ibanchor"></section>
<h6><div class="ibccanchor"><section class="ibanchor" id ="Analgesia_&amp;_pain_management"></section><hr><h3 style="text-align: center;">Analgesia &amp; pain management</h3><p><a href="#top">(back to contents)</a></p><hr></div></h6>
<h4><strong>Berlin definition requires four criteria <span style="color: #c8c8c8;">(<a style="color: #c8c8c8;" href="https://pubmed.ncbi.nlm.nih.gov/22797452/">22797452</a>)</span></strong></h4>
<ul><li>Lung ultrasonography:<span style="color: #c8c8c8;">(<a href="https://pubmed.ncbi.nlm.nih.gov/18442425/">18442425</a>)</span> B-lines.</li>
<li>&#x26a0;&#xfe0f; Avoid NSAIDs in AKI <span style="color: #c8c8c8;">(<a href="https://pubmed.ncbi.nlm.nih.gov/21996380/">21996380</a>, <a href="https://pubmed.ncbi.nlm.nih.gov/21144988/">21144988</a>)</span>.</li>
<li>&#x1f4a1; Use dexmedetomidine at 0.5 mcg/kg/hr. See DVT prophylaxis <a href="#DVT_prophylaxis">&#x1f4d6;</a></li></ul>
<h6><div class="ibccanchor"><section class="ibanchor" id ="Volume_status_&amp;_diuresis"></section><hr><h3>Volume status &amp; diuresis</h3></div></h6>
<p>Last reading of the page.</p>
<h6><div class="ibccanchor"><section class="ibanchor" id ="Questions_&amp;_discussion"></section><h3>Questions &amp; discussion</h3></div></h6>
<p>To keep this page small and fast, questions are elsewhere.</p>
<div id="abt-bibliography" class="abt-bibliography"><h4><strong>References</strong></h4><ul><li>01976875 Risk of MI.</li></ul></div>
</div></article>
"""
let ibccFirst = ReadAloudText.fromHTML(ibcc, fragment: "Analgesia_%26_pain_management", stopFragment: "Volume_status_%26_diuresis")
precondition(ibccFirst.hasPrefix("Analgesia & pain management."), ibccFirst)
precondition(!ibccFirst.contains("back to contents") && !ibccFirst.contains("2279") && !ibccFirst.contains("1844") && !ibccFirst.contains("2114"), ibccFirst)
precondition(ibccFirst.contains("Berlin definition requires four criteria.") && ibccFirst.contains("Lung ultrasonography: B-lines."), ibccFirst)
precondition(ibccFirst.contains("Warning: Avoid NSAIDs in AKI.") && ibccFirst.contains("Tip: Use dexmedetomidine at 0.5"), ibccFirst)
precondition(!ibccFirst.unicodeScalars.contains { $0.value >= 0x1F000 || $0.value == 0xFE0F } && !ibccFirst.contains("Last reading"), ibccFirst)
let ibccLast = ReadAloudText.fromHTML(ibcc, fragment: "Volume_status_%26_diuresis", stopFragment: nil)
precondition(ibccLast.contains("Last reading of the page.") && !ibccLast.contains("Questions") && !ibccLast.contains("Risk of MI"), ibccLast)
precondition(ReadAloudText.speakable("in 2019 (n=1234567 patients) and (PMID: 23509136).") == "in 2019 (n=1234567 patients) and.")
precondition(ReadAloudText.speakable("in such patients.(12345678).") == "in such patients." && ReadAloudText.speakable("wait...") == "wait...")
precondition(ReadAloudPronunciation.apply("BiPAP at PEEP 8 cmH2O; RASS 0; dexmedetomidine") == "bye pap at PEEP 8 centimeters of water; rass 0; dex med eh tom ih deen")

// Passages break at sentences near the target length.
let long = Array(repeating: "This sentence is about forty characters.", count: 20).joined(separator: " ")
let parts = ReadAloudText.chunks(long, target: 120)
precondition(parts.count > 4 && parts.allSatisfy { $0.hasSuffix(".") }, "\(parts)")

// PubMed XML: title and labelled abstract sections.
let xml = """
<PubmedArticleSet><PubmedArticle><MedlineCitation><Article><ArticleTitle>A trial of X.</ArticleTitle>
<Abstract><AbstractText Label="BACKGROUND">Why.</AbstractText><AbstractText Label="RESULTS">Lower risk (hazard ratio, 0.74).</AbstractText></Abstract>
</Article></MedlineCitation></PubmedArticle></PubmedArticleSet>
"""
let abstract = ReadAloudText.pubMedAbstract(Data(xml.utf8))
precondition(abstract == "A trial of X.\nBackground. Why.\nResults. Lower risk (hazard ratio, 0.74).", abstract ?? "nil")
// Pronunciation: whole tokens only, longest first, units expanded.
let spoken = ReadAloudPronunciation.apply("In HFrEF after NSTEMI, TAVR or CABG; CHA2DS2-VASc 3; COR 1, LOE B-R; MAP 65 mm Hg. HFrEFs and DECOR stay.")
precondition(spoken == "In H F ref after N stemmy, tavver or cabbage; chads two vask 3; class of recommendation 1, level of evidence B R; MAP 65 millimeters of mercury. HFrEFs and DECOR stay.", spoken)
// Layout: running text first (recommendation table in place), then figures and tables, caption first.
func prose(_ t: String, _ x: CGFloat = 42) -> ReadAloudLayout.Line { .init(text: t, size: 7.7, x: x, width: 224) }
func small(_ t: String) -> ReadAloudLayout.Line { .init(text: t, size: 6.2, x: 60, width: 150) }
let laidOut: [ReadAloudLayout.Line] = [
    prose("4.2.7. Blood Pressure Management"), prose("Hypertension is common in CCD and is a major"),
    .init(text: "Recommendations for Blood Pressure Management", size: 7.4, x: 42, width: 190),
    .init(text: "1. In adults with CCD, nonpharmacologic strategies are recommended.", size: 7.4, x: 156, width: 257),
    prose("risk factor for events. Treatment lowers the risk of"),
    .init(text: "TABLE 12", size: 7.0, x: 56, width: 30),
    .init(text: "Nonpharmacologic Strategies for Blood Pressure Management", size: 7.0, x: 56, width: 200),
    small("Weight loss"), small("Best goal is ideal body weight"), small("DASH dietary pattern"),
    prose("MACE in these patients. The recommendations apply"), prose("to individuals with CCD who have hypertension and"),
    prose("are treated with lifestyle and medication therapies"), prose("as described in the sections that follow below."),
    .init(text: "FIGURE 8 Lipid Management in Patients With CCD", size: 7.0, x: 56, width: 200),
    small("Colors correspond to Class of Recommendation."),
]
let (bodyLines, visualBlocks) = ReadAloudLayout.split(laidOut)
precondition(visualBlocks.count == 2 && visualBlocks[0].first == "TABLE 12" && visualBlocks[0].contains("Weight loss"), "\(visualBlocks)")
precondition(visualBlocks[1].first?.hasPrefix("FIGURE 8") == true, "\(visualBlocks)")
precondition(bodyLines.contains("Recommendations for Blood Pressure Management") && bodyLines.contains("MACE in these patients. The recommendations apply"), "\(bodyLines)")
precondition(!bodyLines.contains { ReadAloudLayout.isCaption($0) || $0 == "Weight loss" }, "\(bodyLines)")
let layoutSpoken = ReadAloudLayout.ordered(laidOut)
precondition(layoutSpoken.range(of: "as described in the sections")!.lowerBound < layoutSpoken.range(of: "Figures and tables.")!.lowerBound
    && layoutSpoken.range(of: "Figures and tables.")!.lowerBound < layoutSpoken.range(of: "TABLE 12")!.lowerBound, layoutSpoken)
precondition(!ReadAloudLayout.isCaption("Figure 3-2 shows") && !ReadAloudLayout.isCaption("see (Table 2) for") && ReadAloudLayout.isCaption("Table 4. Stages"))
let headingAt = ReadAloudLayout.find("4.2.7. Blood Pressure\nManagement", in: "risk.4.2.7.Blood Pressure Management text")
precondition(headingAt.map { "risk.4.2.7.Blood Pressure Management text"[$0...].hasPrefix("4.2.7.") } == true)

// Citation markers in every form seen in the bundled guidelines; clinical numbers survive.
let cited = ReadAloudText.speakable("""
been reported in 1 report (231). Avoid it (77,182,183); improve survival (1-4) and care (2,5-9). \
Reduce ASCVD risk (S3.1-12, S3.1-13). Not performed (S5.4.1-1—S5.4.1-7). Calcium channel blockers (S5.1.5.2-1). \
Quit smoking9 and assess (Tables 6 and 7).1-6 Next [12–14] done.
""")
precondition(!cited.contains("231") && !cited.contains("183") && !cited.contains("1-4") && !cited.contains("2,5-9"), cited)
precondition(!cited.contains("S3.1") && !cited.contains("S5.4") && !cited.contains("S5.1") && !cited.contains("12–14"), cited)
precondition(cited.contains("in 1 report.") && cited.contains("Quit smoking and assess (Tables 6 and 7). Next done."), cited)
for keep in ["HR 0.74; 95% CI 0.65–0.85", "Class 2a", "eGFR <30 mL/min/1.73 m2", "4.2.3.4. Reproductive", "SGLT2 inhibitors",
             "CHA2DS2-VASc of 3", "stage 3 CKD", "(n=42)", "(30%)", "in 2019 (2019)", "dose 1–2 mg", "at least 1 report"] {
    precondition(ReadAloudText.speakable(keep) == keep, "\(keep) -> \(ReadAloudText.speakable(keep))")
}

// Auto check-off: about 85% of passages heard through.
precondition(ReadAloudText.heardEnough(heard: 1, of: 1) && !ReadAloudText.heardEnough(heard: 0, of: 1))
precondition(ReadAloudText.heardEnough(heard: 9, of: 10) && !ReadAloudText.heardEnough(heard: 8, of: 10))
precondition(ReadAloudText.heardEnough(heard: 17, of: 20) && !ReadAloudText.heardEnough(heard: 16, of: 20) && !ReadAloudText.heardEnough(heard: 0, of: 0))

// Highlight mapping: sentences find their source lines despite removed citations and joined hyphens.
let sourceLines = ["4.2.7. Blood Pressure Management", "Hypertension is a well-established risk factor for CVD20",
                   "and is highly prevalent (S4.2.7-1). Treatment of hyper-", "tension lowers risk.(12,13) Another sentence here."]
let cleanSentences = ReadAloudText.sentences(ReadAloudText.cleanPDF(sourceLines.joined(separator: "\n")))
let spokenSentences = cleanSentences.map { (ReadAloudText.cleanPDF(sourceLines.joined(separator: "\n")) as NSString).substring(with: $0) }
let spans = ReadAloudAlign.spans(sentences: ["Figures and tables."] + spokenSentences, lines: sourceLines)
precondition(spans[0] == nil, "\(spans)")
precondition(spans.last! == 3...3 && spans.contains { $0 == 2...3 }, "\(spokenSentences) \(spans)")
precondition(ReadAloudText.word(in: "In TAVR patients", matching: 5, of: 20).map { ("In TAVR patients" as NSString).substring(with: $0) } == "TAVR")

print("read-aloud text checks passed")
