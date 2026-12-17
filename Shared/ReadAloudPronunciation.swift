import Foundation

/// Respellings applied just before speech so on-device voices say cardiology and ICU terms the way
/// they are spoken on rounds. Matches are case-sensitive whole tokens. Add entries here when a term
/// is misread; keep respellings free of periods so passages still split at real sentence ends.
enum ReadAloudPronunciation {
    static let terms: [(String, String)] = [
        // Heart failure and scores
        ("HFrEF", "H F ref"), ("HFpEF", "H F peff"), ("HFmrEF", "H F M R E F"), ("HFimpEF", "H F improved E F"),
        ("CHA2DS2-VASc", "chads two vask"), ("CHA₂DS₂-VASc", "chads two vask"), ("CHADS2", "chads two"),
        ("HAS-BLED", "has bled"), ("NYHA", "N Y H A"), ("GDMT", "G D M T"), ("NT-proBNP", "N T pro B N P"),
        // Coronary and structural
        ("STEMI", "stemmy"), ("NSTEMI", "N stemmy"), ("NSTE-ACS", "N S T E A C S"), ("CABG", "cabbage"),
        ("TAVR", "tavver"), ("TAVI", "tavvy"), ("SAVR", "savver"), ("TEER", "teer"), ("LAAO", "L A A O"),
        ("iFR", "i F R"), ("DAPT", "dapt"), ("LVOT", "L V O T"), ("RVOT", "R V O T"), ("TAPSE", "tapsy"),
        ("LVEF", "L V E F"), ("GLS", "G L S"),
        // Devices and ICU
        ("LVAD", "L vad"), ("RVAD", "R vad"), ("ECMO", "eck mo"), ("VA-ECMO", "V A eck mo"), ("VV-ECMO", "V V eck mo"),
        ("IABP", "I A B P"), ("ARDS", "ards"), ("FiO2", "F I O 2"), ("PaO2", "P A O 2"), ("SpO2", "S P O 2"),
        ("ScvO2", "S C V O 2"), ("PaCO2", "P A C O 2"), ("CRRT", "C R R T"), ("PADIS", "paddis"),
        // ICU terms common in Partner's IBCC readings
        ("CPAP", "see pap"), ("BiPAP", "bye pap"), ("HFNC", "high flow nasal cannula"), ("ROSC", "rosk"),
        ("qSOFA", "quick sofa"), ("RASS", "rass"), ("CAM-ICU", "cam I C U"), ("POCUS", "poke us"),
        ("VExUS", "vexus"), ("SIADH", "S I A D H"), ("ECPR", "E C P R"), ("cmH2O", "centimeters of water"),
        ("cm H2O", "centimeters of water"), ("mEq/L", "milliequivalents per liter"), ("mOsm/kg", "milliosmoles per kilogram"),
        ("dexmedetomidine", "dex med eh tom ih deen"), ("cisatracurium", "sis a tra cure ee um"),
        ("rocuronium", "rock you row nee um"), ("andexanet", "an dex a net"), ("idarucizumab", "eye da roo siz you mab"),
        // Drug classes
        ("SGLT2i", "S G L T 2 inhibitor"), ("SGLT2", "S G L T 2"), ("ARNI", "arnee"), ("MRA", "M R A"),
        ("PCSK9", "P C S K 9"), ("GLP-1 RA", "G L P 1 receptor agonist"), ("DOAC", "dee oak"), ("NOAC", "no ack"),
        // Drugs voices often misread
        ("mavacamten", "mava cam ten"), ("aficamten", "a fee cam ten"), ("finerenone", "fin er en own"),
        ("tafamidis", "taff a midis"), ("vericiguat", "vary sig you at"), ("inclisiran", "in cli sir an"),
        ("sotagliflozin", "so ta gli flow zin"), ("dapagliflozin", "dappa gli flow zin"),
        ("empagliflozin", "empa gli flow zin"), ("sacubitril", "sa cue bi trill"), ("ticagrelor", "tie ca grel or"),
        ("semaglutide", "sema glue tide"), ("tirzepatide", "tir zep a tide"), ("acoramidis", "a cor a midis"),
        // Trials
        ("DAPA-HF", "dappa H F"), ("EMPA-REG", "empa reg"), ("COAPT", "co apt"), ("SELECT-LIFE", "select life"),
        // ACC/AHA recommendation tables
        ("COR", "class of recommendation"), ("LOE", "level of evidence"), ("B-R", "B R"), ("B-NR", "B N R"),
        ("C-LD", "C L D"), ("C-EO", "C E O"),
        // Units
        ("mm Hg", "millimeters of mercury"), ("mmHg", "millimeters of mercury"), ("mL/min/1.73 m2", "mL per minute per 1.73 square meters"),
        ("kg/m2", "kilograms per square meter"), ("mg/dL", "milligrams per deciliter"), ("mmol/L", "millimoles per liter"),
        ("mL/kg/min", "mL per kilogram per minute"), ("mcg/kg/min", "micrograms per kilogram per minute"),
    ]

    private static let rules: [(NSRegularExpression, String)] = terms
        .sorted { $0.0.count > $1.0.count }
        .compactMap { pair in
            let (term, spoken) = pair
            let pattern = "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: term) + "(?![A-Za-z0-9])"
            return (try? NSRegularExpression(pattern: pattern)).map { ($0, NSRegularExpression.escapedTemplate(for: spoken)) }
        }

    static func apply(_ text: String) -> String {
        var s = text
        for (regex, template) in rules {
            s = regex.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
        }
        return s
    }
}
