import Foundation

/// A new size comparison for every day of weeks 4 to 40, used by Today, the widgets and the timeline page.
/// Weeks 4 to 23: every item has a nominal size in millimetres (`dailySizeMM`, its usual longest dimension).
/// Sizes never shrink from one day to the next, and from 5w 0d each is within 0.8 to 1.25 times the typical length
/// that day (`Gestation.lengthToday`: Robinson CRL curve weeks 5 to 13, NHS weekly figures after); week 4 within
/// 0.5 to 1.5. Each item is one that a standard emoji actually shows (blueberry 🫐, cherry 🍒, head of garlic 🧄 ...),
/// except the seeds of weeks 4 and 5, which have no emoji (🌱/🌾 stand in). Emoji 15.0 or older (iOS 17).
/// Fixed 2026-12-15: week 7 had opened on "a grape" (about 2 cm) at 7w 0d and then stepped down to "a peanut".
/// From week 24 the items are the earlier weekly list, matched loosely to typical weight; not yet size-checked.
/// Sizes are the usual singleton references; these are typical-for-age sizes, not the babies' measurements.
extension Gestation {
    static let dailySizes: [[String]] = [
        /*  4 */ ["a poppy seed", "an amaranth seed", "a mustard seed", "a grain of couscous", "a chia seed", "a grain of millet", "a grain of quinoa"],
        /*  5 */ ["a radish seed", "a nigella seed", "a hemp seed", "a coriander seed", "a peppercorn", "a flaxseed", "a lentil"],
        /*  6 */ ["a grain of rice", "an apple seed", "a pea", "a navy bean", "a black bean", "a sunflower kernel", "a coffee bean"],
        /*  7 */ ["a blueberry", "a peanut", "a pinto bean", "a kidney bean", "a lima bean", "a hazelnut", "an olive"],
        /*  8 */ ["a grape", "a cherry", "a large olive", "a cherry tomato", "a kumquat", "a Brussels sprout", "a quail egg"],
        /*  9 */ ["a strawberry", "a chestnut", "a walnut", "a button mushroom", "a small apricot", "a key lime", "a date"],
        /* 10 */ ["a crab apple", "a pearl onion", "a large strawberry", "a cremini mushroom", "an apricot", "a plum", "a baby carrot"],
        /* 11 */ ["a head of garlic", "a shallot", "a hen's egg", "a clementine", "a jalapeño", "a kiwi", "a snow pea pod"],
        /* 12 */ ["a new potato", "a Seckel pear", "a tangerine", "a vine tomato", "a duck egg", "a small apple", "a lemon"],
        /* 13 */ ["a peach", "a red onion", "a Roma tomato", "a green apple", "a small avocado", "a red potato", "a navel orange"],
        /* 14 */ ["a yellow onion", "a Honeycrisp apple", "an ear of baby corn", "a beefsteak tomato", "a Bartlett pear", "an avocado", "a bell pepper"],
        /* 15 */ ["a large tomato", "a hand of ginger", "a mango", "a baby banana", "a large avocado", "a russet potato", "a Persian cucumber"],
        /* 16 */ ["a small eggplant", "a Kent mango", "a small coconut", "a small sweet potato", "a large bell pepper", "a croissant", "a soft pretzel"],
        /* 17 */ ["a Kirby cucumber", "a large mango", "a head of broccoli", "a baby pineapple", "a baking potato", "a sweet potato", "a small cantaloupe"],
        /* 18 */ ["a carrot", "a head of iceberg lettuce", "a small zucchini", "a bunch of grapes", "a medium eggplant", "a large sweet potato", "a baby bok choy"],
        /* 19 */ ["a banana", "a large carrot", "a Japanese sweet potato", "a head of butter lettuce", "a large bunch of grapes", "a large coconut", "a small loaf of bread"],
        /* 20 */ ["a Chinese eggplant", "a loaf of sourdough", "a head of bok choy", "a bunch of bananas", "a yam", "a head of napa cabbage", "a plantain"],
        /* 21 */ ["an English cucumber", "a demi-baguette", "a bunch of kale", "a bunch of rainbow carrots", "a bunch of Swiss chard", "a bunch of green onions", "a bunch of baby bananas"],
        /* 22 */ ["a large loaf of bread", "a green coconut", "a sub roll", "a bunch of dandelion greens", "a bunch of beet greens", "a large plantain", "a bunch of broccoli rabe"],
        /* 23 */ ["a bunch of turnip greens", "a bunch of Chinese broccoli", "a bunch of bok choy", "a stalk of celery", "a sourdough batard", "a giant carrot", "a foot-long hot dog"],
        /* 24 */ ["an ear of corn", "a bunch of collard greens", "a head of frisée", "a bunch of carrots", "a bunch of mustard greens", "an Armenian cucumber", "a stalk of Brussels sprouts"],
        /* 25 */ ["a zucchini", "a loaf of rye bread", "a bunch of spinach", "a bunch of turnips", "a bunch of fennel", "a red kuri squash", "a head of savoy cabbage"],
        /* 26 */ ["a cucumber", "a bunch of broccolini", "a head of green leaf lettuce", "a carnival squash", "a kabocha squash", "a head of red cabbage", "a breadfruit"],
        /* 27 */ ["a head of cauliflower", "a head of Romanesco", "a loaf of ciabatta", "a turban squash", "a Galia melon", "a buttercup squash", "a small pineapple"],
        /* 28 */ ["an eggplant", "a loaf of challah", "a bunch of leeks", "a Persian melon", "a durian", "a bag of apples", "a large head of broccoli"],
        /* 29 */ ["a butternut squash", "a large kabocha squash", "a loaf of pumpernickel", "a bag of clementines", "a large spaghetti squash", "a canary melon", "a large red cabbage"],
        /* 30 */ ["a cabbage", "a large pomelo", "a large bunch of bananas", "a bag of oranges", "a large durian", "a Hami melon", "a casaba melon"],
        /* 31 */ ["a coconut", "a large head of cauliflower", "a large turban squash", "a large Galia melon", "a bag of grapefruit", "a sugar pumpkin", "a large breadfruit"],
        /* 32 */ ["a bunch of celery", "a big head of napa cabbage", "a large daikon radish", "a long loaf of Italian bread", "a large red kuri squash", "a five-pound bag of potatoes", "a big bunch of rainbow chard"],
        /* 33 */ ["a pineapple", "a large jicama", "a five-pound bag of carrots", "a five-pound bag of flour", "a crenshaw melon", "a large butternut squash", "a large Hami melon"],
        /* 34 */ ["a cantaloupe", "a large pineapple", "a five-pound bag of onions", "a Santa Claus melon", "a large bunch of celery", "a half-gallon of milk", "a large cabbage"],
        /* 35 */ ["a honeydew melon", "a large crenshaw melon", "a bag of rice", "a long Armenian cucumber", "an overgrown zucchini", "a large stalk of Brussels sprouts", "a long loaf of French bread"],
        /* 36 */ ["a head of romaine", "a sugar baby watermelon", "a medium hubbard squash", "a snake gourd", "a big head of savoy cabbage", "a large bunch of leeks", "a large canary melon"],
        /* 37 */ ["a leek", "a large honeydew melon", "a large casaba melon", "a small winter melon", "a big bag of apples", "a big bag of oranges", "a big sack of onions"],
        /* 38 */ ["a stalk of rhubarb", "a jumbo cantaloupe", "a large sugar baby watermelon", "a big bag of flour", "a big bag of potatoes", "a gallon of milk", "a big bag of carrots"],
        /* 39 */ ["a watermelon", "a jumbo honeydew melon", "a small jackfruit", "a big bag of sweet potatoes", "a gallon of orange juice", "a big bag of lemons", "a big bag of clementines"],
        /* 40 */ ["a pumpkin", "a large winter melon", "a large hubbard squash", "a big round watermelon", "a sack of potatoes", "a big wheel of cheese", "a large pumpkin"]
    ]

    /// Nominal size of each item in weeks 4 to 23, millimetres, same shape as those rows of `dailySizes`.
    /// Never decreases day to day; checked against `lengthToday` in Tests/fuel-podcasts.swift.
    static let dailySizeMM: [[Double]] = [
        /*  4 */ [1, 1, 1.5, 1.5, 2, 2, 2],
        /*  5 */ [2.2, 2.5, 3.2, 3.5, 4, 4.5, 5],
        /*  6 */ [6, 6.5, 7, 8, 8.5, 9, 10],
        /*  7 */ [10, 12, 12, 14, 15, 16, 17],
        /*  8 */ [18, 20, 21, 22, 24, 25, 27],
        /*  9 */ [28, 30, 31, 32, 34, 35, 38],
        /* 10 */ [38, 38, 39, 40, 42, 44, 48],
        /* 11 */ [50, 52, 55, 56, 58, 60, 62],
        /* 12 */ [62, 63, 64, 65, 66, 67, 70],
        /* 13 */ [70, 72, 74, 76, 78, 80, 83],
        /* 14 */ [85, 88, 90, 92, 95, 97, 99],
        /* 15 */ [101, 104, 106, 108, 110, 112, 115],
        /* 16 */ [116, 117, 117, 118, 118, 119, 120],
        /* 17 */ [121, 124, 127, 130, 133, 136, 140],
        /* 18 */ [145, 146, 147, 148, 150, 152, 155],
        /* 19 */ [160, 165, 170, 175, 180, 185, 190],
        /* 20 */ [256, 258, 259, 261, 263, 264, 265],
        /* 21 */ [267, 269, 270, 272, 274, 275, 276],
        /* 22 */ [278, 280, 281, 283, 284, 286, 287],
        /* 23 */ [289, 290, 292, 293, 295, 297, 300]
    ]

    /// One emoji per daily item, same shape as `dailySizes`. Weeks 4 to 23 show the item itself (seeds excepted);
    /// from week 24, the closest match. Emoji 15.0 or older, so every one draws on iOS 17. The widgets show one per baby: two for twins.
    static let dailyEmoji: [[String]] = [
        /*  4 */ ["🌱", "🌾", "🌱", "🌾", "🌱", "🌾", "🌾"],
        /*  5 */ ["🌱", "🌱", "🌱", "🌱", "🧂", "🌱", "🫘"],
        /*  6 */ ["🍚", "🍎", "🫛", "🫘", "🫘", "🌻", "☕"],
        /*  7 */ ["🫐", "🥜", "🫘", "🫘", "🫘", "🌰", "🫒"],
        /*  8 */ ["🍇", "🍒", "🫒", "🍅", "🍊", "🥬", "🥚"],
        /*  9 */ ["🍓", "🌰", "🌰", "🍄", "🍑", "🍋", "🌴"],
        /* 10 */ ["🍎", "🧅", "🍓", "🍄", "🍑", "🍑", "🥕"],
        /* 11 */ ["🧄", "🧅", "🥚", "🍊", "🌶️", "🥝", "🫛"],
        /* 12 */ ["🥔", "🍐", "🍊", "🍅", "🥚", "🍎", "🍋"],
        /* 13 */ ["🍑", "🧅", "🍅", "🍏", "🥑", "🥔", "🍊"],
        /* 14 */ ["🧅", "🍎", "🌽", "🍅", "🍐", "🥑", "🫑"],
        /* 15 */ ["🍅", "🫚", "🥭", "🍌", "🥑", "🥔", "🥒"],
        /* 16 */ ["🍆", "🥭", "🥥", "🍠", "🫑", "🥐", "🥨"],
        /* 17 */ ["🥒", "🥭", "🥦", "🍍", "🥔", "🍠", "🍈"],
        /* 18 */ ["🥕", "🥬", "🥒", "🍇", "🍆", "🍠", "🥬"],
        /* 19 */ ["🍌", "🥕", "🍠", "🥬", "🍇", "🥥", "🍞"],
        /* 20 */ ["🍆", "🍞", "🥬", "🍌", "🍠", "🥬", "🍌"],
        /* 21 */ ["🥒", "🥖", "🥬", "🥕", "🥬", "🧅", "🍌"],
        /* 22 */ ["🍞", "🥥", "🥖", "🥬", "🥬", "🍌", "🥦"],
        /* 23 */ ["🥬", "🥦", "🥬", "🥬", "🍞", "🥕", "🌭"],
        /* 24 */ ["🌽", "🥬", "🥬", "🥕", "🥬", "🥒", "🥬"],
        /* 25 */ ["🥒", "🍞", "🥬", "🥔", "🌿", "🎃", "🥬"],
        /* 26 */ ["🥒", "🥦", "🥬", "🎃", "🎃", "🥬", "🍈"],
        /* 27 */ ["🥦", "🥦", "🍞", "🎃", "🍈", "🎃", "🍍"],
        /* 28 */ ["🍆", "🍞", "🥬", "🍈", "🍈", "🍎", "🥦"],
        /* 29 */ ["🎃", "🎃", "🍞", "🍊", "🎃", "🍈", "🥬"],
        /* 30 */ ["🥬", "🍊", "🍌", "🍊", "🍈", "🍈", "🍈"],
        /* 31 */ ["🥥", "🥦", "🎃", "🍈", "🍊", "🎃", "🍈"],
        /* 32 */ ["🥬", "🥬", "🥕", "🥖", "🎃", "🥔", "🥬"],
        /* 33 */ ["🍍", "🥔", "🥕", "🌾", "🍈", "🎃", "🍈"],
        /* 34 */ ["🍈", "🍍", "🧅", "🍈", "🥬", "🥛", "🥬"],
        /* 35 */ ["🍈", "🍈", "🍚", "🥒", "🥒", "🥬", "🥖"],
        /* 36 */ ["🥬", "🍉", "🎃", "🥒", "🥬", "🥬", "🍈"],
        /* 37 */ ["🥬", "🍈", "🍈", "🍈", "🍎", "🍊", "🧅"],
        /* 38 */ ["🌿", "🍈", "🍉", "🌾", "🥔", "🥛", "🥕"],
        /* 39 */ ["🍉", "🍈", "🍈", "🍠", "🧃", "🍋", "🍊"],
        /* 40 */ ["🎃", "🍈", "🎃", "🍉", "🥔", "🧀", "🎃"]
    ]

    /// Today's item as emoji, one per baby, such as "🫘🫘" for twins at 6w 0d.
    func sizeEmoji(babies: Int) -> String? {
        guard week >= 4, week - 4 < Self.dailyEmoji.count, (0..<7).contains(day) else { return nil }
        return String(repeating: Self.dailyEmoji[week - 4][day], count: min(max(babies, 1), 2))
    }

    /// Today's comparison, such as "a pine nut" at 6w 3d; nil before week 4 and after week 40.
    static func dailySize(week: Int, day: Int) -> String? {
        guard week >= 4, week - 4 < dailySizes.count, (0..<7).contains(day) else { return nil }
        return dailySizes[week - 4][day]
    }

    /// The list as a JSON array of weeks (index 0 = week 4), for the timeline page's script.
    static var dailySizesJSON: String {
        (try? JSONEncoder().encode(dailySizes)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}
