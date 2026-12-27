import Foundation

struct NoteCleanupEvalCase: Sendable {
  let name: String
  let raw: String
  let target: String
}

enum NoteCleanupEvalSet {
  static let cases: [NoteCleanupEvalCase] = [
    .init(name: "workshop-plan", raw: "For the BAT I wanna start preparing for the June BAT and essentially and essentially I just wanna like get especially soldering and wiring and testing down like consistently throughout like this span of time and yeah", target: "Start preparing for the June BAT, especially soldering and wiring and testing, consistently throughout this span of time."),
    .init(name: "call-priya", raw: "so um I need to like call Priya tomorrow about the the invoice and uh yeah that's basically it", target: "Call Priya tomorrow about the invoice."),
    .init(name: "groceries", raw: "okay remind me to buy milk and eggs and uh maybe bread if we're out of bread", target: "Buy milk and eggs, and maybe bread if we're out."),
    .init(name: "restart", raw: "the meeting is at three no wait the meeting is at four on Thursday", target: "The meeting is at four on Thursday."),
    .init(name: "hedges", raw: "I think maybe we should kind of probably move the launch to June because the design is sort of not done", target: "I think maybe we should probably move the launch to June because the design is not done."),
    .init(name: "negation-kept", raw: "do not send the report to Marcus until legal signs off like I really mean it", target: "Do not send the report to Marcus until legal signs off."),
    .init(name: "numbers", raw: "we need uh twelve chairs and like three tables for the event on May 5th", target: "Need twelve chairs and three tables for the event on May 5th."),
    .init(name: "gym", raw: "I wanna go to the gym more like four times a week you know and actually stick to it", target: "Go to the gym four times a week and stick to it."),
    .init(name: "repeat-phrase", raw: "I need to email the landlord I need to email the landlord about the leak in the kitchen", target: "Email the landlord about the leak in the kitchen."),
    .init(name: "idea", raw: "idea for the app so basically users should be able to like pin notes to the top and um also search by tag", target: "App idea: let users pin notes to the top and search by tag."),
    .init(name: "study-math", raw: "tonight I should do like the calculus problem set and then review the chapter on integrals yeah", target: "Tonight: do the calculus problem set, then review the chapter on integrals."),
    .init(name: "travel", raw: "we're flying to Tokyo on the 14th and uh coming back on the 22nd I think", target: "Flying to Tokyo on the 14th and coming back on the 22nd."),
    .init(name: "recipe", raw: "so for the sauce you just like take two cloves of garlic and um fry them in olive oil for like a minute", target: "For the sauce, take two cloves of garlic and fry them in olive oil for a minute."),
    .init(name: "work-update", raw: "quick update the API migration is like mostly done and uh we just need to finish the auth part", target: "API migration is mostly done; just need to finish the auth part."),
    .init(name: "reading", raw: "I wanna read at least thirty pages every night before bed you know consistently", target: "Read at least thirty pages every night before bed, consistently."),
    .init(name: "birthday", raw: "oh and don't forget it's Sam's birthday on Saturday so we need to get a gift um something small", target: "Don't forget Sam's birthday on Saturday; get a small gift."),
    .init(name: "budget", raw: "the budget for the trip is like eight hundred dollars maybe a bit more but not more than a thousand", target: "Trip budget is eight hundred dollars, maybe a bit more, but no more than a thousand."),
    .init(name: "spanish", raw: "I want to practice Spanish every morning for like twenty minutes before work", target: "Practice Spanish every morning for twenty minutes before work."),
    .init(name: "dentist", raw: "schedule the dentist appointment uh for sometime next week preferably in the afternoon", target: "Schedule the dentist appointment for next week, preferably in the afternoon."),
    .init(name: "essay", raw: "the essay needs a stronger intro and like the conclusion is kind of weak so I need to fix both", target: "The essay needs a stronger intro and the conclusion is weak, so fix both."),
    .init(name: "project-deadline", raw: "the project is due on Friday the twentieth and I haven't started the slides yet", target: "The project is due on Friday the twentieth and I haven't started the slides."),
    .init(name: "run", raw: "I'm gonna run five miles on Sunday um training for the half marathon in October", target: "Run five miles on Sunday, training for the half marathon in October."),
    .init(name: "meeting-notes", raw: "notes from the call with Dana she said that the pricing is final and that we should uh follow up next Tuesday", target: "Call with Dana: she said pricing is final and we should follow up next Tuesday."),
    .init(name: "chores", raw: "gotta do laundry and clean the bathroom and also like take out the trash tonight", target: "Do laundry, clean the bathroom, and take out the trash tonight."),
    .init(name: "book", raw: "recommendation from Alex read Sapiens it's apparently really good", target: "Alex's recommendation: read Sapiens; it's really good."),
    .init(name: "short-clean", raw: "buy printer paper", target: "Buy printer paper."),
    .init(name: "vocabulary", raw: "learn ten new vocabulary words every day and uh review them at night", target: "Learn ten new vocabulary words every day and review them at night."),
    .init(name: "meds", raw: "take the vitamin with breakfast not on an empty stomach", target: "Take the vitamin with breakfast, not on an empty stomach."),
    .init(name: "pitch", raw: "for the pitch we should lead with the problem like the customer pain and then show the demo", target: "For the pitch, lead with the customer pain, then show the demo."),
    .init(name: "rambling-cycling-goal", raw: "so uh my goal is to like increase my weekly cycling from six miles to ten by August and I'm gonna do a loop every Sunday", target: "Goal: increase my weekly cycling from six miles to ten by August, with a loop every Sunday."),
    .init(name: "multi-1", raw: "okay so for tomorrow I need to um finish the slides for the the board meeting and then and then send them to Karen before noon and I should probably also like print a copy", target: "Tomorrow: finish the slides for the board meeting and send them to Karen before noon. Probably print a copy."),
    .init(name: "multi-2", raw: "the trip to Lisbon is booked for the third of April and we're staying five nights you know and I still need to um reserve the rental car", target: "Lisbon trip booked for the third of April, five nights. Still need to reserve the rental car."),
    .init(name: "multi-3", raw: "idea for the newsletter basically we should do a monthly roundup like of the best notes and uh also maybe a short interview with a user", target: "Newsletter idea: a monthly roundup of the best notes and maybe a short interview with a user."),
    .init(name: "multi-4", raw: "don't forget to like water the plants on Friday and and also the cat needs her medicine twice a day not once", target: "Water the plants on Friday. The cat needs her medicine twice a day, not once."),
  ]
}
