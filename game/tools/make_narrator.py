#!/usr/bin/env python3
"""Records the narrator's lines (the old wizard) with ElevenLabs text to speech.

  python3 tools/make_narrator.py                 # record the lines that have no .ogg yet
  python3 tools/make_narrator.py tut_walk ev_huge   # record these again

Text: assets/voice/narrator/lines.json ({id: text}; [chuckles], [pause], [sighs] ... are voice tags,
the game removes them from the subtitles). Output: assets/voice/narrator/<id>.ogg (mono Vorbis).
The voice is the stock ElevenLabs voice used in the trailer (tools/trailer_voice/lines.json).
Needs the ELEVENLABS_API_KEY environment variable (or a network proxy that adds the key) and ffmpeg.
After a new recording, check that the words came out right: the game's own speech to text
(server/transcribe.js) is a quick way.
"""
import json, os, subprocess, sys, tempfile, urllib.request

GAME = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(GAME, 'assets', 'voice', 'narrator')
VOICE_ID = 'JBFqnCBsd6RMkjVDRZzb'   # "George", a stock voice
MODEL = 'eleven_v3'


def record(text, out_ogg):
    body = json.dumps({'text': text, 'model_id': MODEL, 'voice_settings': {'stability': 0.5}}).encode()
    req = urllib.request.Request(f'https://api.elevenlabs.io/v1/text-to-speech/{VOICE_ID}?output_format=mp3_44100_128',
                                 data=body, headers={'Content-Type': 'application/json'})
    key = os.environ.get('ELEVENLABS_API_KEY')
    if key:
        req.add_header('xi-api-key', key)
    with urllib.request.urlopen(req, timeout=120) as r, tempfile.NamedTemporaryFile(suffix='.mp3', delete=False) as f:
        f.write(r.read())
        mp3 = f.name
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', mp3, '-ac', '1', '-ar', '44100', '-c:a', 'libvorbis', '-q:a', '4', out_ogg], check=True)
    os.unlink(mp3)


def main():
    lines = json.load(open(os.path.join(DIR, 'lines.json')))
    ids = sys.argv[1:] or [k for k in lines if not os.path.exists(os.path.join(DIR, k + '.ogg'))]
    for k in ids:
        if k not in lines:
            print('unknown line', k)
            continue
        record(lines[k], os.path.join(DIR, k + '.ogg'))
        print('recorded', k)


if __name__ == '__main__':
    main()
