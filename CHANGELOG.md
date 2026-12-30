# Changelog

## 1.3.0 — 2026-12-30

The changes you are most likely to notice:

- Parola records first and writes the text after you stop, so a speech model can no longer cut a recording short.
- The Library, the player and the widgets draw each recording by its own sound, in the colors of the people who speak.
- Dictation has a style that is only a small sign at the text cursor. It moves with your voice.
- Summaries by Apple Intelligence no longer make up tasks for a lecture, an interview or small talk.
- Parola needs far less of the processor while you dictate, while it transcribes and while it waits for an answer.
- The iPhone and iPad app gets its first update since 1.0: find out who speaks, search by a half-remembered sentence, correct, split and trim, translate, share a part, and ask your library a question.

### Recording and transcription
- Parola now records first and writes the text after you stop, for the microphone and for meetings, so nothing the model does can cut a recording short. To see the words while you record, turn it on in Settings, Microphone and Settings, Meetings, also if you have seen them until now. Each says what it costs. Dictation and Live Captions work as before.
- Transcribe recordings is a switch in Settings, Microphone, by the name it has on the iPhone. It replaces the menu When a recording stops, and keeps what you had chosen there.
- While the text of a recording is being written, the Library shows it at the top with how far it is and how long it still needs, and the sidebar comes back. The recording's own page says that it is saved and that you can leave.
- If Parola quit before a recording had its text, the question at the next start says that the recording is saved.
- A recording that Parola brings back after a crash stands under the day it was made.
- A recording has its colors from the first second: teal for your microphone, violet for the Mac's sound, and your own color once a person is marked as you.
- A long recording no longer loses its speakers because telling them apart takes more than three minutes.
- A recording whose transcription failed says why when you open it later, and offers Try Again.
- The notice after a recording uses its current title, and no longer covers the recording's own page.
- The model list recommends one model, the same as Settings, and People shows how long each person talks.
- Cohere no longer drops the words around laughter or music. When a model got stuck, Parola says so, and not that the file is damaged.

### Library and transcripts
- The Library opens on your recordings: one Filter button, folder cards only while the sidebar is closed, and every recording under its day. Model and language for the next file are in the + menu.
- The cards in the Library draw each recording by its own sound, in the colors of the people who speak. You see who talked, how much, and where it went quiet. The player does the same, strong where you have listened and lighter ahead.
- Each row in the Library shows the recording's sound, in the colors of the people who speak.
- The player's line is as wide as the page. Point at a person in the column to see when they speak; click their circle to keep it so.
- Parola remembers where you stopped in each recording. It opens at the top, and Go on at 25:12 takes you there.
- Correcting a line leaves the page as it was, with the cursor where you clicked.
- Times in a transcript are set in the same face as the rest. The typewriter face is still there, in Settings, Appearance.
- A marked moment is called a flag everywhere, and stands with its name over its paragraph.
- Share, … and Record stay in the same place on every tab of a recording. Read Aloud, Format and Ask AI are in the … menu.
- The column beside a transcript shows chapters and flags. The outline is in the … menu beside Chapters.
- The buttons at the foot of the sidebar are rows, called Quick Actions. While the sidebar is closed they no longer come into the Library; Show Quick Actions in its … menu brings them there.
- Export the part you choose, as text or as sound: select its segments, or right-click a selection.
- The preview in Export shows a document in a normal typeface.

### Dictation
- Dictation's Near field indicator is now a small green sign under the text cursor, with your voice in it. Point at it for Stop, Cancel and the menu. It opens by itself for words, errors and downloads. The other styles stay as they are.
- The Near field indicator of dictation finds the text cursor in Terminal, Chrome, Visual Studio Code and apps built like them. In TextEdit and other Mac apps it no longer covers part of the line you're writing.
- Where an app doesn't say where its text cursor is, the Near field indicator stands at the field, or low in the window you're typing in. It used to go to the foot of the screen.
- With the indicator on Hidden, dictation no longer draws a sound meter nobody sees. Once a message had been shown, it kept the processor busy in every dictation after it.
- What you dictate into a password field goes to no AI any more, on this Mac or online. It's typed as you said it, without cleanup, translation, snippets or your word list, and no copy stays on the clipboard. The words don't show while you speak either. When an app doesn't say in time whether a field is a password field, no online service gets the words.
- Whether dictation is transcribed while you speak is a switch of its own, in Settings, Dictation.

### Summaries, prompts and Chat
- Summaries by Apple Intelligence no longer make up tasks for a lecture, an interview or small talk. If a lecture sets homework, that is listed. In a meeting they find more of the tasks.
- The line under a recording's title says what was said, such as "Street party on Saturday, June 12, twenty tables". It used to begin with "The recording is about" most of the time. On the iPhone too.
- A short recording gets one to three chapters, not ten.
- Chat keeps apart who says what. It used to join two facts of a short recording into one that nobody said.
- Generate Chapters works on short recordings: it often came back with a single chapter or none. Each chapter starts where its subject comes up.
- Chapter titles always begin with a capital.
- Titles, summaries and tasks stay in the recording's language.
- A long or repetitive transcript no longer ends a prompt with "too long".
- When a prompt, summary, chapters or tasks fail, Try Another Model runs it once with another model you have set up.
- The built-in prompts' names are spelled one way in every menu, and in Chat a prompt you choose stands there by its name.
- The field in Chat and Ask Library shines softly while the cursor is in it, in the colors of the voices. After you send a question a light runs round it until the first word of the answer. With Reduce Motion it stands still.
- Text that a text expander or another app puts into the question field in Chat and Ask Library is taken as typed, also while the cursor is elsewhere. It used to show there with Send greyed out.

### Words and search
- Search finds a word behind its article: esame finds l'esame, and it no longer matters which apostrophe you type.
- After you correct a name in a transcript, Parola offers to always write it that way. For any other word, select it, right-click it and choose Always Write It This Way.
- A word in your list that turns a name into a longer one, such as Rossi into De Rossi, no longer doubles it where the text has the longer one already.
- Custom vocabulary has moved from Settings, Transcription Defaults to Settings, Words, and is called Vocabulary for Whisper. What you had typed there is still there.
- Words are counted in Japanese, Chinese, Thai and other text without spaces.
- The language list no longer leaves a gap when you search.

### Settings
- The search in Settings knows the settings by their names and by many everyday words, in all five languages. Accents and the order of the words don't matter. Its list no longer keeps rows that don't match. Under a page it says which setting it found there.
- Settings hides most rows that don't apply. The switches for shortcuts and notifications stand in line with the others.
- Where a permission is missing, Settings has the button that opens it: for notifications, the calendar, a Personal Voice and the screen in dictation. If your model can't show the words while you record, Settings, Microphone says so.
- Settings, Dictation shows the default language, and Hidden mentions the style that is only a small sign at the cursor.
- Removing an AI service asks first.

### General
- Voices nobody has named are called in the app's language, such as Voce 1 or Sprecher 1, on the Mac and the iPhone, in what you copy or export and in the text files that auto-export and watched folders write. Summaries, chapters and answers that speak of them read the same. Files for other programs, such as JSON and CSV, keep Speaker 1.
- Hide personal data notices when macOS has no data to find names with, as on a Mac short of memory. It then hides every word that could be one and says so; before, a name could stay.
- Buttons and menus look the same in every window, sheet and Settings page, and plain facts such as a length or a folder no longer look like buttons.
- Dark mode has the same black on every page.
- The Italian texts say who speaks in plain words, and several others read less stiffly.
- An empty Library says that Parola also dictates.
- The message about a better speech model stands at the top of the Library. It used to lie over the last rows.
- While you wait for an answer in Chat or Ask Library, Parola uses next to no processor time. The three dots alone took up to a third of a processor core.
- While a recording is transcribed, the ring in the sidebar and the progress bars need far less processor time.
- Live Captions and the Live Transcript panel use much less processor time while nobody speaks.
- On the command line, `--output-dir` works for a single file as well. Its text used to go to the terminal only.

### iPhone and iPad
Together with what 1.2.0 lists for the iPhone and iPad.

- Titles, summaries and tasks stay in the recording's language, and words are counted in Japanese, Chinese, Thai and other text without spaces.
- A long or repetitive transcript no longer ends a prompt with "too long".
- Search finds a word behind its article: esame finds l'esame, and it no longer matters which apostrophe you type.
- Naming one line changes that turn only when the person is already in the recording, and Parola says when two people would become one. Before, every line of that person changed, with no way back.
- While you type a question in Chat, the keyboard no longer closes when the transcript changes, as it did once speakers had been detected.
- The question field in Chat and Ask Library is lit in the colors of the voices while you write in it and while the answer is on its way. In Low Power Mode the light stands still.
- Undo takes back a speaker's name and a deleted note.
- Search finds a sentence you half remember and opens at it.
- Play from Here and the time beside a line play. Touching the text no longer loses your place: a new one counts after ten seconds of listening.
- You can search the library while Parola records.
- When a recording breaks off, a button opens what was saved, and after a full disk another opens Storage.
- A file without sound is refused with the reason, and no longer becomes an empty recording. A recording without speech says so, and can be transcribed again from its page.
- What came of detecting speakers stands under that recording's title. Hear a speaker's voice in Names…, and name one from its chip.
- Share a part of a recording as sound.
- Live Captions say that they aren't saved, and can be copied.
- After a new recording, a filter that would hide it is cleared. Recover All in Recently Deleted brings back only what your search shows.
- VoiceOver reads the times in a recording with one voice, and a line plays when activated.
- The Italian texts say who speaks in plain words, and several others read less stiffly.
- A recording's page asks again for its sound when the phone was too busy to read it, where the player used to keep a flat line.
- A recording that Parola brings back after it was closed stands under the day it was made, with its length.
- In the largest text sizes, words, ignored phrases and stopped downloads in Settings show whole.
- On an iPad, notes, the summary, Chat, speaker names and Ask Library stand beside the text, and you correct a line where it stands.
- Changing the size of the window on an iPad no longer closes what is open or loses what you typed. Held upright, the text has the whole screen.
- The iPad app has a menu bar and the Mac's keys. The first ⌘Z takes back the last correction.
- Drop audio and video files on the iPad's window, or import several at once. Drag lines and recordings into other apps.
- While a recording runs on an iPad, take notes for it under the one you are reading. Find in a transcript and listen at the same time.
- Opening a recording shows its name, date and player at once, and the text fades in under them. The bar with Search no longer lies over Play.
- The library is calmer: quieter signs, grey headings, no line after the last recording of a group. "Library" no longer fades while a message stands under it.
- Touch and hold a recording to see its sound larger. In the largest text sizes the library shows the sound again.
- A tap on a recording in Recently Deleted offers Recover or Delete.
- Above a transcript, tap a speaker to see only their lines, and again to see everyone's.
- A recording has the same color and shape everywhere: in the library, the player and the widgets, on the Lock Screen and while its text is written. In the dark it is brighter.
- The recording page shows the sound larger, and stands still when you mark a moment or write a note.
- The Dynamic Island shows the whole time and the sound as it comes in.
- A marked moment is a star everywhere, also in the player.
- Buttons come in two sizes, and Stop and Undo in messages are easier to hit.
- The library draws the sound of the top recordings first.
- Starting a recording or keyboard dictation no longer holds up the screen while iOS switches the audio on.
- Parola now records first and writes the text after you stop. No model runs meanwhile, which leaves the phone more battery and memory. If iOS closes the app before the text is done, Parola goes on with it when you open it again. If you want to see the words while you record, choose that in Settings, which says what it costs.
- Settings is in a new order, with one question for when a recording gets its text: after you stop, while you record, or only when you ask.
- Settings says when your model isn't downloaded yet, and what Detect speakers, Translate to English and the vocabulary do. VoiceOver says which word, phrase or rule a switch is for.
- The recording page shows the sound larger, and the marks and notes you make with their times. With an iPhone on its side it shows the sound too, and the note you are typing.
- An iPad has more on its screen at once: Chat opens beside the transcript when there is room, notes stay open beside a recording, and with no transcript open there are buttons to record, import a file and ask the library.
- Correct the words of a line: touch and hold it and choose Edit Text.
- Detect speakers finds out who says what once the text is saved, on the device. Switch it on in Settings, or choose Detect Speakers in the ⋯ menu of a recording you have.
- Find and replace in a transcript, one by one or all at once, with Undo.
- Split a line where someone else begins and say who it is, or join it with the line above.
- Trim Audio cuts the start, the end or the middle of a recording, and the text goes with it. The original can be restored for 30 days.
- Skip Silences, a list of chapters, and controls on the Lock Screen and headphones while a transcript plays. The playback speed is remembered.
- Share a transcript as text, Word, PDF, Markdown or subtitles, or share its audio.
- Select several recordings in the library to share, label, pin or delete them together: choose Select in the ⋯ menu, or draw two fingers down the list.
- After you delete a recording, Undo brings it back.
- The library can show only one person's recordings, or those of today, the last 7 or the last 30 days, also during a search.
- Translate a transcript line by line on the device, and read it under the original or in its place.
- A question in Chat or Ask Library that gets no answer stays, with the reason and Try Again. Ask Library gives each recording one number and lists its sources with title, day and moments.
- An empty library shows one button to record and one to import a file.
- The menu of a transcript is shorter: what you do most stands at its head, and what belongs to the audio is together.
- Delete Audio also deletes the audio of a trimmed recording's original.
- The widgets draw each recording by its own sound, as the library does, and This week shows how much you recorded each day.
- The sheet for sending a file to Parola shows what you send the way the library will.
- Stop opens the recording's own page, ready for a name. Its sound fills with color as the text is written.
- Swipe a running recording down and read another one meanwhile. A bar shows its time and stops it.
- The recording page says how much room is left when the device is nearly full. Discarding asks in the middle of the screen and says how long the recording is, and a pause keeps the sound on screen.
- After Wait for Wi-Fi, the text of an older recording comes once the model is here. It never did.
- If Parola closes unexpectedly while it records, a notification says so within about a minute. The recording up to then is in the library, as before.
- The Lock Screen draws the sound of a quiet recording too. It used to stay a flat line unless someone spoke close to the device.
- Scroll ahead while a recording plays and the page stays with you; Go on at 2:05 takes you back. Parola remembers where you stopped in each recording.
- A search result opens at the sentence that was found.
- Transcripts are set in paragraphs, with a name where the speaker changes and times for a single voice.
- Drag along the sound to see who speaks there and what they say. The speed is beside the player's buttons.
- A recording without a name goes by its first words everywhere in the app. Tap its title to rename it.
- Share has Part of It…, for the lines you choose.
- Storage in Settings shows what recordings and models take, deletes audio while keeping the text, and makes old recordings smaller.
- The language list has every language the speech models know.
- The library's title and filters scroll away, and a search inside a filter can be widened to everything.
- The introduction explains the speech model and a refused microphone, and offers the Action Button only where there is one.
- Recently Deleted selects, recovers and deletes like the library.
- What you record is called a recording everywhere, and a transcript is its text.
- Pages line up on the large iPhones, headings in the library no longer run into the recordings, and no text shows through the player.
- A transcript opens at its top, with no line marked before you press Play.
- With the phone on its side a transcript has the whole width, and the player takes one row.
- A recording that can't get its text by itself offers Transcribe and says why, in place of waiting for good. A shortcut that stops a long recording says that the text is still being written.
- The menu of prompts has a sign beside each, and their names are spelled one way.
- A recording with places the model could not read says that a part is missing, as on the Mac.
- The library draws each recording by its own sound, in the colors of the people who speak, and so does the player. A recording without text shows its sound on its page.
- In dark mode, links, menus and the skip buttons are easier to read.
- The pages for words, ignored phrases and export rules are easier to read: the few things everyone needs first, the rest under More.
- A recording without a name is listed as Voice recording until it has words, not by a date that stands beside it anyway.
- Before a model is downloaded without Wi-Fi, Parola asks the same way everywhere: how large it is, that your recording is safe, and Download Now, Wait for Wi-Fi or Not Now. Until now a small bubble turned up in odd places, with no way to say no. The library shows what a download waits for, and the recordings that wait with it get their text by themselves.
- An error message says in its title what happened, not Something went wrong.
- An hour of recording takes about 20 MB instead of 230. Parola makes the audio smaller once the text is done. Recordings you already have stay as they are.

## 1.2.1 — 2026-12-29

- Going from Dictations back to the Library no longer closes Parola. It could happen since 1.1.0 to anyone with a dictation in the history.
- An empty Library, folder or kind no longer pushes the sidebar out of the window.
- After a search, Play starts at the sentence you found, not at the beginning.
- No line is marked in a recording before you play it.
- A recording from the same weekday last week shows its date. It used to read like today.

## 1.2.0 — 2026-12-28

- Chat with Apple Intelligence answers sooner in recordings short enough to be read whole, up to about 20 minutes: it reads the transcript when you open Chat, and once instead of at every question.
- Dictation cleanup, prompts, Chat and Ask Library no longer stop at a quoted insult or threat, as in a witness statement or a history lecture, with Apple Intelligence.
- A recording in Italian, Spanish, French or German that Apple Intelligence first turns down gets its title more often.
- Chat answers about a long recording no longer open with "I am a foundation model developed by Apple", and one that gets too long keeps what it has.
- The Action items prompt no longer copies square brackets from its own instructions.
- Ask Library finds a recording by the title the library shows for it.
- Whisper and Parakeet models are downloaded in the version Parola was tested with.
- Parola suggests Parakeet Ultra on every Mac if it speaks your languages, and Whisper Turbo if not. Ultra made fewer mistakes in our tests. The model you use now stays.
- The sources of an answer in Ask Library count from 1, in the order the answer uses them.
- A speech model that can't be loaded no longer ends the recording. It goes on without live text, and you can transcribe it afterwards.
- From 26 February 2027, when OpenAI switches Whisper off, files sent to OpenAI are transcribed by GPT-Transcribe. It gives no times, so the lines of those transcripts are placed approximately.
- OpenAI switches GPT-4o mini off on 14 January 2027. A service you set up with it moves to GPT-6 Luna, the model OpenAI names in its place. New Anthropic services start with Claude Haiku 5.5.

### iPhone and iPad
- Transcribe recordings, a new switch in Settings. With it off, Parola saves only the audio, and you transcribe a recording when you want its text. The Mac has the same under Settings, Microphone, When a recording stops.
- After Stop, a recording is read once more as a whole, as on the Mac, which corrects mistakes in the live text. Settings has a switch for it, and Low Power Mode skips it with a model that takes long.
- Parakeet Ultra and Cohere Transcribe 2.0 Nano are here too, on an iPhone or iPad with 6 GB of memory or more. Ultra is the recommended model if it speaks your languages: it made about half the mistakes of Whisper Small in our comparison, and reads two and a half minutes of sound in about a second on an iPhone 12 Pro Max.
- A recording can run on a Parakeet model, without a Whisper model beside it.
- A model gets ready right after its download, and after an update, so the first recording no longer waits for it.
- Whisper Large v3 Turbo comes in a compact form of 630 MB, for the iPhone 13 Pro, the iPhone 14 and newer ones and for iPads with an M1, an A15 or later. It is the recommended model there for languages Parakeet doesn't speak. The full-size Turbo, Large v3 and Distil are no longer offered on an iPhone, unless you have them already.
- Ask Library answers questions across your recordings. Each answer lists the recordings it comes from, and a tap opens one at that line. Siri and Shortcuts can ask too.
- Catch Me Up, on the recording page, sums up what has been said so far while the recording goes on.
- The widgets are laid out anew: a larger Record button, two recordings on the medium one and five on the large one. When a recording can't start from a widget or Control Center, Parola opens and says why.
- A recording started from a widget or Control Center shows on the Lock Screen and in the Dynamic Island, where iOS refused it before.
- With the clear or tinted Home Screen, the widgets' Record and Stop buttons no longer turn into blank white shapes. Stop is as large as Record.
- In dark mode the widgets' green is easier to read, and a recording made today is listed with its time.
- The introduction suggests a model for the language you pick there.
- Catch Me Up no longer writes "(no speaker)".
- A recording without a name is listed by its first words, in place of a date. The widgets call it Voice recording.
- On an iPad, a file shared while Parola is open beside the other app is picked up at once.
- A chat answer goes on when you close the page or lock the phone for a moment, and is there when you come back. A first question that gets no answer now says why.
- Chat reads the new text after Transcribe Again.
- A recording made while the speech model is still downloading shows how far the download is, and is transcribed when it ends.
- Playback keeps its place when a new transcription arrives, and pauses when a recording starts.
- A prompt's result no longer disappears when you run another prompt on a different recording.
- Closing Live Captions and starting a recording right away could leave the recording without sound.
- A silent recording said "Waiting for speech..." in English in every language.
- A recording that can't start during a call says that the microphone is in use.
- Opening a transcript from a widget or a notification closes the Settings page in front of it.

## 1.1.0 — 2026-12-25

The changes you are most likely to notice:

- Ask Library answers questions across your recordings and shows the lines each answer comes from. Catch Me Up, in the live transcript panel, sums up a meeting still being recorded.
- Edit by voice: select text in any app and say what to change. You can also ask a question aloud, or speak and have the text go in translated.
- During a recording you can write notes that keep their time, and mute or change the microphone.
- A transcription opens at once on the page its text ends on. With Whisper the first lines come within seconds.
- Cohere Transcribe 2.0 Nano made the fewest mistakes in our tests on Italian and on voices far from the microphone, and Parakeet TDT Ultra is the fastest model. Apple Speech transcripts get word timings and speakers.
- Trim Audio… cuts parts out of a recording, and Compare with Previous shows what a new transcription changed.
- The Library can list your next meetings from the calendar, and Join & Record opens the call and records it.
- Qwen3.5 4B, a language model you can download, writes summaries and answers on your Mac. Hide personal data puts placeholders in what you export, copy or send.

### Dictation
- Edit by voice: select text, hold Shift with the dictation shortcut and say what to change ("shorter", "in English"). The result replaces the selection, and History keeps the original. With nothing selected, what you ask for is written at the cursor.
- Ask by voice: record a shortcut in Settings ▸ Shortcuts and ask about the selected text or your library. Nothing is typed unless you press Insert.
- Dictate and translate, another shortcut there, writes what you say in the language you picked.
- Dictation reads the text around the cursor, to continue your sentence and spell its names. Settings ▸ Dictation turns this off. Password fields are never read, and an online service gets the text only if you allow it there.
- Corrections and Find & Replace are one list now, in Settings ▸ Words and Snippets ▸ Words. Each entry applies to dictation, transcripts or both. Your entries move over on their own.
- When you fix a misheard word right after dictating it, Parola adds the pair to Words and offers Undo. Learn from my fixes turns this off.
- In terminal apps, line breaks become spaces, so a long dictation doesn't run as several commands.
- Parola can press Return after the text goes in, always or when you end with "send". Off by default, and each app can differ.
- A mouse button can start dictation, and a key other than Escape can cancel it.
- Spoken punctuation works in Spanish, French and German too.
- Snippets can have several lines and fill in the date, the clipboard or your name. The cleanup no longer rewrites them.
- Fits the app, a new cleanup style, is casual in chat apps, formal in email and leaves your words as spoken elsewhere.
- Apply Prompt to Selection, in the dictation menu, runs a saved prompt on selected text in any app.
- A dictation cut short by a quit or a crash comes back in History, ready to transcribe or delete.
- Transcribe With, in a dictation's menu in History, runs its audio again on another model.
- When the cleanup changes a number, a date or a name you said, Parola asks again, then puts your words in as spoken.
- Parola says when the microphone hears nothing at the start of a dictation, and offers other models when yours doesn't speak your language.
- A cleanup model on this Mac gets ready while you speak, so the text arrives sooner.

### AI
- Ask Library (⌘⇧A) searches the whole library, a folder, a person, recent days or the recordings you pick. A click on a source opens it at that line. Apple Intelligence answers on this Mac, also for Catch Me Up, unless you pick another service for Library questions in Settings ▸ AI ▸ AI Services.
- Qwen3.5 4B can be downloaded in Settings ▸ AI ▸ AI Services (2.7 GB, on Macs with 8 GB of memory or more) and picked for any AI task. Nothing leaves the Mac.
- Summaries have a Meeting style: what was decided, what is still open, and who does what by when. Automatic uses it for recorded meetings with two or more speakers; Standard stays the default.
- Follow-up email, a new prompt, writes a short email from a meeting, and Open in Mail starts a message with it.
- Add to Reminders… puts the action items you choose in a list in Apple Reminders.
- When people in a transcript say their name or are called by it, Parola offers it for the unnamed speaker. Nobody is named until you choose Use. Settings ▸ People turns this off.
- Answers and summaries show headings, lists and tables instead of Markdown marks.
- When a model refuses a part of a long transcript, the summary covers the rest and says which minutes are missing. It used to fail as a whole.

### iPhone and iPad
This is the first version made for the App Store. If you built the app from source before, this is new:

- Summaries, notes with their times, labels and the Words list, as on the Mac.
- You can name one turn, merge two speakers, and delete a recording's audio but keep its transcript.
- A red microphone in the library records with one tap, and the Lock Screen shows the last line heard.
- Live Captions work with Parakeet and Apple Speech too, and go on after a call.
- Without Apple Intelligence, as on an iPhone 12, summaries, prompts and chat aren't shown, and Settings says why. A summary or chat that came with a transcript can still be read.
- Only models your iPhone has the memory for are offered. With 6 GB, Whisper Small is the recommended one. A first start chooses it on every phone, no longer Whisper Tiny.
- For an hour of sound or more, an iPhone 12 or 13 says about how long the transcription takes.
- Settings, menus and lists are in a clearer order, with your own ignored phrases before the suggested ones.
- After a call, a recording tries for longer to go on, and a notification says so when it is still paused.
- "Not Now" to a model download records on without words, to transcribe later. It used to record nothing.
- The screen stays on during Live Captions, and what was said before a lock stays on the page.
- A recording started from Control Center says why it can't run while Live Activities are off.
- Long recordings use less battery and storage.
- Labels, speakers, captions and other small pages are easier to read, and so are buttons in the dark.
- Holding a line of a transcript no longer cuts its first letters.
- The app is in Spanish, French and German too.
- Siri and Shortcuts ask for the unlock before they read or change transcripts. Actions that couldn't run there are gone, and the dictation keyboard is left out for now.
- A recording stops and says why when the iPhone is full, and waits when the microphone goes away. One with words missing is transcribed again from its audio.
- A recording is kept when you lock the phone right after Stop, and a file when its transcription fails.
- Sharing or importing a very large video could make Parola crash at every start. It no longer does.
- A tapped notification opens its transcript, and a file received by AirDrop no longer stays behind in Files.
- On iPad, Delete Audio could erase the audio of another recording, and emptying Recently Deleted could take a transcript you had just recovered. Neither happens now.
- When the date jumps ahead, Recently Deleted keeps everything for three more days.

### Recording and meetings
- Notes, on the Stage and in the Recording menu, opens a notepad beside the live text. Afterwards they are in a Notes tab, where a click on a time plays it. Automatic exports leave them out, and so does Send To unless you turn on Notes for a destination.
- Mute your microphone from the pill, the Stage, the menu bar item or the Recording menu. The recording goes on, with silence where you were muted.
- Change the microphone during a recording from the Stage or the menu bar item. The recording stays in one file and in time.
- Show upcoming meetings from Calendar, in Settings ▸ Meetings, lists them in the Library, and Parola asks to record each when it starts. Join & Record is there when the event has a call link. Off by default.
- Suggest speaker names from the calendar, also there and off by default, offers the names of the people invited. Link to Calendar Event… gives an older recording an event's title and guests.
- FaceTime calls count as meetings, so Parola offers to record them, or does so with Record without asking on.
- Settings ▸ Shortcuts has shortcuts to pause, mark and mute a recording from any app.
- A marker can have a label, such as Decision or Question: hold the marker button, now on the recording pill too.
- Parakeet too shows the words of a microphone recording as you speak. Show the words while you record, in Settings ▸ General, turns this off.
- Parola says when the microphone, the call or the recorded app sends no sound, and when a recording has been paused for five minutes.
- Copy Notice for Participants, in the Recording menu, copies a line for the call's chat that says you are recording.
- A recording left waiting because you started another is transcribed once that is over.

### Transcription
- You can go to the Library while a file is transcribed. A row at the top of the sidebar leads back.
- Cohere Transcribe 2.0 Nano works in 14 languages, on files and finished recordings, not on live text or dictation.
- Parakeet TDT Ultra is faster and more accurate than Parakeet v3, which stays for anyone who has it.
- Apple Speech transcripts have word timings when Word timestamps is on, and Detect speakers works on them.
- Transcribe Link takes several links at once, and a YouTube playlist offers all its videos or only the first.
- With an online service picked for files, several files added at once now go there too, and each row in the Queue names it.
- Transcribe Again and a watched folder can use an online service too, and so can a custom AI service once its transcription model is named.
- A watched folder has its own choice of exporting the recording and the AI summary.
- Add Model…, in Settings ▸ Local Models, adds a WhisperKit model folder of your own.
- Downloads of models and voices go on from where they stopped, beside other work, and wait for Wi-Fi on a limited connection unless you press Download Anyway.
- Settings ▸ Local Models recommends a model, repairs a damaged one and offers unused ones for deletion.

### Working with transcripts
- Trim Audio… cuts the silence at both ends or any stretch in the middle, and plays the result first. Lines, flags and chapters move with the audio. The original stays in Recently Deleted for 30 days; Restore Original brings it back.
- Transcribe Again keeps the transcript it replaces. Compare with Previous shows the changes word by word, a click plays them, and Keep This One keeps either transcript.
- Hide personal data puts placeholders for names, phone numbers, addresses and words of your own in what you export, copy, share or send. A second switch, in Settings ▸ AI ▸ AI Services, does it for online services and puts the real words back in the answer. Both are off by default. Some can be missed, so look it over. Audio transcribed online, programs connected through MCP and the `parola` command still get every word.
- A thin band under the player shows who speaks when.
- A click on a speaker's name renames all turns or only that one. The Speakers sheet shows how long each person spoke, plays their voice and merges two into one.
- Send To can create a note in Bear or Apple Notes.
- Copy Time (⌃⌘C) copies the player's time, Copy Timestamp a line's, and Copy Flags as Timestamps a list of your flags.

### Library
- View ▸ as Grid shows the library as cards.
- Labels have colors and a section in the sidebar, where you can rename, merge and delete them.
- Keep only the transcript, in Settings ▸ General, deletes the audio of each new recording or file a day after it's transcribed. Delete audio after does so after 30, 90 or 365 days. Both are off by default, and Keep Audio spares a recording.
- Delete Audio… works on several rows at once.
- File ▸ Export Library as CSV… writes your transcripts to one file, and Import Meetings from CSV… reads such a file or another app's.
- Statistics has one choice of week, month, year or all for the whole page.

### General
- Three desktop widgets: Last Transcript, Record and Today. Settings ▸ General can keep titles out of them.
- Install updates automatically, in Settings ▸ General ▸ Updates, installs them when you quit Parola. Off by default.
- After an update, Parola shows once what is new. Help ▸ What's New in Parola brings it back.
- Short tips, one a day at most, point out recent features. Settings ▸ General turns them off.
- The Supertonic voices for Read Aloud need one new download (about 172 MB) after this update.
- The introduction is one page. Parola works with Apple Speech at once, and the Library offers a more accurate model to download.

### Command line
- Settings ▸ MCP & Automation installs a `parola` command that updates with the app. `--version` shows its build.
- `parola library search`, `show` and `export` read your library, and `parola ask` answers a question across it with Apple Intelligence.
- `parola words` and `parola snippets` list, add and remove entries. All but listing needs the automation bridge.
- `parola transcribe` shows its progress, and `--save-to-library` keeps the transcript and its audio in the library.
- `parola app` sends commands to the running Parola. `parola app transcribe --wait` queues files there and follows them.
- On a managed Mac, an environment variable can no longer replace the configuration for `parola` and `parola-mcp`.

### Automation
- Settings ▸ MCP & Automation connects Claude Code, Cursor and Codex with one button. The settings block shown before didn't work in Codex.
- Keep transcripts in the Library, also there, saves what a connected program or the `parola` command transcribes.
- New MCP tools read a whole transcript, ask the library, rename, label and move an entry, add a note, and change Words.
- `parola mcp --allow <folder>` keeps the MCP tools' files inside the folders you name and turns off deleting and changing settings. Edits need `--allow-edits`: [docs/mcp.md](docs/mcp.md).
- The first `parola://` link that would start a recording, a meeting or dictation now asks you, and the answer holds until you quit Parola.
- New links search, open a Settings page or a tab, start a meeting and title a recording: [docs/links.md](docs/links.md).
- `parola_transcribe` no longer replaces a file at `output_path` unless you pass `overwrite: true`.
- Parola asks before a program on the automation bridge adds an online AI service or changes its address.
- Parola also asks before such a program deletes a recording, its audio or your dictations for good.
- Add to Note, an action in Shortcuts, adds text to the note on a transcript line.
- On the bridge, `startBatch` and `addBatchFiles` take a language, a model and export choices, and `waitForAutomationConsent` waits for your answer.

### Improved
- The Settings list has 18 rows instead of 27. Customization is now Appearance, Record Meetings is Meetings, and Ignored Segments is Ignored Phrases. The search still finds the old names.
- When something fails, the message says what happened and what you can do, in your language.
- File transcription runs in a separate process. If it crashes, only its own jobs fail, and its memory goes back to the Mac when the model unloads.
- VoiceOver opens a transcript with one press, flips the switches in Settings, finds each side of a meeting and says when a transcription, a summary or an answer is done.
- You can leave Transcribe Again while it runs. A notification tells you when a transcription fails or the Queue stops, and Send To and exports say when they are done.
- Sheets, the Queue and the library's pages have a clearer order. The Library shows one row of folders, and Show All brings the rest.
- Controls light up under the pointer, speaker colors are easier to tell apart, and scrolling a transcript is smoother.
- A file you gave a name keeps it as its title. The AI title is for recordings and for names like REC_0001, with the file's name beside it, and Settings ▸ General shows it always or never. Transcripts you already have stay as they are.
- Detect Speakers… finds out who is talking in a transcript without speakers. It is in the Transcript menu and, under People, in the column beside the text.
- At the usual window size a transcript's Share button is in the toolbar. Format and Ask AI are under … beside it.
- Right-click a wrong word and choose Edit Segment to correct its line.
- The empty Library says what Microphone and System Audio are for, and Dictations names the key to hold.
- Dictation waits while macOS asks about the microphone, and says when it may not use it. It used to say that the microphone didn't respond or that no sound came in.
- A download that gets no answer says that it is waiting for the connection.

### Fixed

Recordings:

- In a recording of one app, what it played after a silence came too early, on top of your own words, and lines could go missing from the transcript. The end of your side could be cut off. Recordings you already have stay as they are.
- In a meeting, your microphone stays in step with the other side: in long meetings, after a pause, and when it drops out for a while.
- When a microphone drops out for a second and carries on, what you say next keeps its place in the recording. It used to move forward by the time that was missing.
- What is said during a pause stays out of the recording. A moment of it could get in, and on a busy Mac several seconds.
- A recording stops before the disk is full and says why, and Parola no longer says a recording was saved when it wasn't. It also records when the library is on another disk.
- One failed step of the speech model no longer ends a recording or a meeting's live text.
- A quit right after a meeting's Stop left its rough live text for good. Parola now finishes the full transcription at the next launch, or marks the text as live.
- When a meeting's full transcription replaced the live text, the chat, summary, chapters and action items you had made were deleted. They stay now, and the Auto-Export files are written.
- Pressing Cancel while a recording finishes no longer saves a transcript with parts missing.
- Sound only in the right channel came out as silence in a recording of the Mac or an app. The online services, and Parakeet in the `parola` command and the MCP server, heard only the left channel of a stereo file.
- Recording an app picks up again when its sound stalls, and no longer hangs or plays at the wrong speed when the output device changes.
- The recording shortcut works while the last recording is still being saved.
- A recording no longer gets the title of a colleague's meeting on a shared calendar.
- When nothing has been heard for 30 minutes, a silent notification says that Parola is still recording, with a button to finish. It never stops by itself.
- A recording that runs past midnight is listed under the day it began. Recordings you already have stay where they are.
- When the Mac's clock is set during a recording, by you or by the network, its time, markers and notes stay right.
- When a screen is unplugged or a lid closed in a meeting, Parola tries for ten seconds to get the Mac's sound back. It used to give up at once.
- A recording of more than 18 hours opens again after a crash.

Transcripts and lists:

- A file deleted, or on a disk pulled out, while it is transcribed leaves its transcript in the library, without the audio. It was lost.
- MP3 files joined into one were transcribed only as far as the first. Parola reads them all, and plays them all.
- Apple Speech heard only the first channel of a file, so an interview with a microphone on each side came out with one of the two people. Transcribe such a file again to get both.
- A file that is cut short or damaged says how much of its sound is missing, and the lines after the damage keep their time.
- A stereo file whose two sides cancel each other out, or a 32-bit recording that is far too loud, no longer gives an empty transcript.
- Parola reads a recording whose recorder switched off before it was finished, and TV recordings (.ts). With ffmpeg it also reads old .avi files and half a download. A file it can't read says why.
- When a video's sound starts late, its lines and subtitles are in time with the picture.
- Parola asks before a quit that would end a transcription, a translation, an export or the burning of subtitles. Files and links that waited are there again at the next launch, and a transcript finished just before the quit is no longer lost.
- An edit, a summary or a chat that couldn't be saved looked saved. Parola now says so.
- The 30-day clean-up of Recently Deleted no longer takes a transcript you have just recovered, and Delete no longer takes rows hidden by a search.
- A library folder that is a link to another disk no longer looks empty.
- When the date jumps ahead, Parola waits three days before it deletes anything by age. A wrong clock could empty Recently Deleted and the dictation history at the next launch.
- Sheets, new names and unfinished edits stay with their own transcript when you open another one.
- Transcribe Again waits for a running file instead of stopping it, runs again when a recording interrupts it, and leaves the earlier transcript open when it fails. Notes written meanwhile no longer end up on another line.
- A list Parola can't read, such as Words after going back to an older version, is no longer replaced by an empty one.
- Going back to an older version no longer deletes the audio of dictations that version can't read.
- A snippet file imported again no longer makes pairs that are deleted together.
- Burning subtitles replaces an existing video only when the new one is whole.
- When part of the audio couldn't be read or transcribed, the transcript says so.
- With words in Custom vocabulary, Whisper got the time of every word wrong and could lose lines.
- Editing a line keeps the timings of the words you didn't change, and a line edited during a translation no longer gets the translation of its old text.
- Two speakers joined under one name keep the person of the one that stays.
- Chinese and Japanese text no longer gets spaces that don't belong there.

Privacy:

- With Include clipboard on, a password copied from a password manager no longer goes to the cleanup model.
- Audio and transcripts no longer follow an online service's redirect to another host.
- Retry on a watched folder's file no longer sends it to the online service picked for files you open.
- Ollama models that run online count as an online service, so Parola asks before it sends them text.
- A watched folder's exports no longer carry the audio file's full path, which sync could take to iCloud. A file exported before gets one numbered copy the next time.
- Through MCP or the automation bridge, a program could read, change or delete a `.parola` document outside the library, permanently delete a transcript still in it, and open any app. None of this is possible now.
- Parola asks before a settings file or a connected program adds a new place your transcripts go to, and before a connected program opens an unfamiliar link.
- Documents from other people are checked more carefully when you open them.
- Only Parola's own actions, shortcuts and links can start dictation.
- A custom AI service gets only the key you saved for its server.
- Parola accepts updates only from a feed signed by its developer.

AI:

- Apple Intelligence often summed up Italian, Spanish, French and German recordings in English, or took minutes. Summaries and titles come in the recording's language now, and a greeting in another language doesn't change it.
- Chapters start at the right line, and a local model no longer loses them when it writes in another language than English.
- When Apple Intelligence gives a chapter the wrong time, Parola moves it to the line its title speaks of, and a long recording no longer lists the same action item again and again.
- A reply that a model cuts off for length is no longer used as if it were whole.
- Long summaries on a slow model no longer fail while it is still working.
- Audio is no longer sent a second time to a slow online service, which could charge twice.
- Chat keeps your question and its reply when you leave the page, and a prompt keeps its answer. Chat also finds the right lines in long transcripts.
- Action items follow a renamed speaker, and summaries sent to Notion and Obsidian keep their headings and lists.
- Professional tone keeps your numbers and names, and the Email cleanup style adds no subject line or greeting.

Everything else:

- On a busy Mac a dictation could type its words twice.
- Two dictations that end at almost the same moment both reach the app. The second could be pasted twice in place of the first.
- A silent dictation, or a pause at the end of one, no longer types [BLANK_AUDIO], [Silence] or an invented sentence into your text.
- Parola no longer crashes in small windows on macOS 27.0.
- The default model stays when the disk with your models isn't connected, and canceling a transcription no longer stops a model download.
- A Whisper model works offline from its first transcription.
- When the speech model crashes during a file, as it can in one of many hours, Parola runs the file once more by itself.
- A file that is still only in iCloud says so when Parola can't read it in time.
- When a hotel's login page or a proxy stops a download, Parola says so.
- Watched folders take files dated in the future, as a recorder with a wrong clock writes them.
- With Fn alone as the dictation key, Fn and a media key no longer start a dictation.
- A transcription no longer slows down for a call when there is none.
- Texts that stayed in English, also in Shortcuts, follow the interface language, and many translations are corrected.
- Speakers are numbered as they first speak. A transcript could start with Speaker 2.
- Lines two people share are split where the voice changes, also between you and the call and in Detect Speakers Again. Many were under the wrong name, or none.

## 1.0.0 — 2026-12-05

The first release. Parola runs speech-to-text on your Mac: files, recordings, meetings and dictation.

### Transcription
- Transcribe audio and video files, links to a page or a media file, or a batch queue.
- Three engines: WhisperKit (Whisper `tiny` to `large-v3_turbo`), Parakeet TDT 0.6B v3 for 25 European languages, and Apple Speech.
- Word-level timestamps, speaker detection and naming, translation, and search across the library.
- One file per speaker (a podcast, an interview) comes out as one transcript with every line under its speaker.

### Recording and meetings
- Record the microphone or system audio, with a prompt when a call starts in a meeting app or a browser.
- Live transcription with speaker labels, and on-screen live captions.
- Flags and chapters while you listen: press M to flag a moment, start a chapter from any line.

### Dictation
- System-wide dictation with per-app rules, snippets, corrections and voice commands.

### Working with transcripts
- Export to SRT, VTT, TXT, DOCX, PDF, FCPXML, LRC and more; burn subtitles into video.
- Full-screen video with the transcript as captions.
- Summaries, chapters and chat through Apple Intelligence, Ollama, or a cloud provider with your own key.
- Read a transcript or a summary aloud with the voices built into macOS or downloaded on-device voices.
- Send finished transcripts to a webhook, an Obsidian vault or Notion.

### Automation
- Watched folders, App Intents and Shortcuts actions.
- The `parola` command-line tool and an MCP server.
- An MDM profile can switch whole features off.

The interface is in English and Italian. Requires macOS 26 on Apple Silicon.
