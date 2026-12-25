# Ultron for iPhone

A voice assistant for the shop that runs entirely on the iPhone. Say "Hey Ultron" while the app is open, ask your question, and it answers out loud. It keeps notes, a job log, timers and its own journal on the phone. Nothing you say leaves the device.

Built for an iPhone 18 Pro Max on iOS 27. It needs iOS 26 or later and Apple Intelligence switched on.

## What has and has not been tested

- Tested: the shared logic in `Core/` (commands, notes, job log, timers, wake phrase matching, sentence splitting, prompt building, memory handling). It compiles and passes 32 unit tests on Linux, and was run through a typed conversation using a small stand-in model.
- Not tested: everything in `App/`. That is the part that talks to the iPhone's microphone, speech recognition, Apple's built-in model and voices. It was written without a Mac and has never been compiled against Apple's tools or run on a phone. Expect the first cloud build to turn up errors that need fixing.

## How it gets onto the phone without a Mac

1. GitHub builds the app on one of its Macs each time the code is pushed (`.github/workflows/build.yml`). The result is a file called `Ultron.ipa`.
2. Sideloadly, a free Windows program, installs that file on the iPhone over a USB cable using your Apple ID.

### One-time setup

1. Create a free account at github.com.
2. Connect GitHub in this conversation so the code can be pushed, the build watched, and compile errors fixed for you.
3. On the Windows laptop, install Apple Devices (or iTunes) from Apple's website, then Sideloadly from sideloadly.io.
4. On the iPhone: Settings, Apple Intelligence and Siri, switch Apple Intelligence on, and leave the phone on Wi-Fi and power until its model has downloaded.

### Each install

1. Download `Ultron-ipa` from the finished build on GitHub (Actions tab, latest run, Artifacts) and unzip it.
2. Plug the iPhone into the laptop, open Sideloadly, drag `Ultron.ipa` in, enter your Apple ID, press Start.
3. On the iPhone: Settings, General, VPN and Device Management, trust your Apple ID. Then Settings, Privacy and Security, Developer Mode, on (the phone restarts).
4. Open Ultron and allow the microphone, speech recognition and notifications.

With a free Apple ID the app stops opening after 7 days and has to be installed again the same way. Your notes and logs stay. The paid Apple Developer Program (99 dollars a year) stretches that to a year.

## Using it

- Say "Hey Ultron" followed by the request, or tap the red eye and talk, or type in the box.
- Tap the eye while it is talking to stop it.
- Built-in commands: remember (a note), what do you remember, forget that, log job (the work), read the job log, set a timer for ten minutes, remind me in ten minutes to (something), cancel timers, what time is it, status report, say that again, plain mode, Ultron mode, attitude level one to five, power down.
- Anything else goes to the model. Questions about brakes, steering, lifting, fuel, airbags and similar are answered plainly, with no character voice.
- The gear opens Settings: character, attitude, voice, pitch, speed, and listening options.
- Notes, job log and journal are plain files: Files app, On My iPhone, Ultron.

## The voice

Ultron uses the voices built into iOS. For your own voice: Settings, Accessibility, Personal Voice, create one, switch on Allow Apps to Request to Use, then reopen Ultron and pick it in Settings. Otherwise download a better system voice under Settings, Accessibility, Spoken Content, Voices, English, and choose it in Ultron's settings. Pitch is lowered a little by default.

## Limits to know about

- iOS only lets an app listen while it is open on the screen. Keep the phone on a charger or mount with Ultron in front. The screen stays awake while it is.
- If the phone is locked or another app is in front, a finished timer shows as a notification instead of being spoken.
- Apple's on-device model is small. It will not know torque specs and is told not to guess. Treat its repair advice as a second opinion and confirm specs in the service manual.
- Apple's safety filter may decline some replies. Plain mode is the fallback if it objects to the character.

## Folders

- `App/` iPhone-only code: listening, speaking, Apple's model, the screen.
- `Core/` shared logic and its tests. Runs anywhere Swift runs.
- `Tools/ultron-cli/` typed test version for a computer, using Ollama as the model: `swift run ultron-cli --model llama3.2:3b`.
- `project.yml` describes the app for XcodeGen. `Package.swift` is only for testing `Core/` on a computer.
