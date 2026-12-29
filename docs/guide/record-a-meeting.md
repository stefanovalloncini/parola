# Record a meeting

Parola records the call as your Mac plays it, and your microphone beside it. Nobody joins the call and nothing is added to it, so the others can't see that you're recording. Tell them.

## Start

When a call starts in Zoom, Teams, FaceTime, Slack or a browser, Parola asks whether to record it. Click **Record Meeting**.

If it doesn't ask, open the menu beside **Record** and choose **System Audio**. That records everything your Mac plays, plus your microphone.

The first time, macOS wants two permissions: the microphone, for your side, and **Screen & System Audio Recording**, for the other people. Whatever the name suggests, Parola doesn't record your screen.

## While it runs

The recording page shows the time and the sound of both sides. Parola saves the audio as it comes in, and writes the transcript when you stop.

To read along, switch on **Show a live transcript while recording** in Settings ▸ Meetings. The model then runs during the call. That takes more power and memory, and if the model brings Parola down, the recording ends there; what was recorded until then is kept. The live text is quick and rough, and the proper transcript replaces it when you stop.

- **Flag** (⌘B) marks the moment, and the flag stands over that paragraph afterwards. Hold the button to give it a name, such as Decision.
- **Notes** opens a page beside the text. Each line remembers when you started it, and a click on its time plays from there afterward.
- **Mute** silences your side only. The others are still recorded.
- **Catch Me Up**, in the **Live transcript** menu if you have one, sums up what was said so far if you came in late.
- **Recording ▸ Copy Notice for Participants** copies a line for the call's chat that says you're recording.

When you switch to another app, a small panel stays on top with the time and a Stop button.

## Stop

Click **Stop** (⌘↩). When the call ends before you do that, Parola asks whether to finish. The recording goes to Meetings in the sidebar.

Your own lines are marked **Me**. The other lines have no name until Parola looks for speakers: turn on **Detect speakers** in Settings ▸ Transcription ▸ Transcription Defaults, or choose **Transcript ▸ Detect Speakers Again…** afterward. It tells the voices apart but doesn't know who they are, so [you give them names](correct-a-transcript.md#who-is-speaking).

## Less to click

These are in Settings ▸ Meetings, all off until you turn them on:

- **Record without asking** starts with the call. **Stop when the call ends** finishes those recordings by itself, 10 seconds after the call.
- **Show upcoming meetings from Calendar** lists today's next meetings in the Library, with a Record button.
- **Name meetings after the calendar event** and **Suggest speaker names from the calendar** use the event for the title and the guest list.
- **Record only the meeting app's audio** leaves out music and notifications. It doesn't work for calls in a browser, and with a few apps it misses the other people. Turn it off if that happens to you.

## Just your microphone

For a lecture, an interview or a note to yourself, click **Record** with **Microphone** chosen. The controls are the same. The text comes when you stop. To see it as you speak, switch on **Show the words while you record** in Settings ▸ Microphone. It needs a Whisper or Parakeet model.

## What can go wrong

- **Parola didn't notice the call.** It knows a call by an app that keeps your microphone on and plays sound. If you join with the microphone off in the app, start the recording yourself.
- **Your headphones sound like a phone.** Bluetooth headphones do that when their microphone is in use. Choose another microphone in Settings ▸ Microphone.
- **The others aren't in the recording.** See [No sound from the other people](when-something-goes-wrong.md#no-sound-from-the-other-people-in-a-call).
