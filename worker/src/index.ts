/**
 * Clicky Proxy Worker
 *
 * Proxies requests to Claude and ElevenLabs APIs so the app never
 * ships with raw API keys. Keys are stored as Cloudflare secrets.
 *
 * Routes:
 *   POST /chat  → Anthropic Messages API (streaming)
 *   POST /tts   → local Kokoro server or ElevenLabs TTS API (see TTS_PROVIDER)
 */

interface Env {
  ANTHROPIC_API_KEY: string;
  ELEVENLABS_API_KEY: string;
  ELEVENLABS_VOICE_ID: string;
  ASSEMBLYAI_API_KEY: string;
  TTS_PROVIDER: string;
  KOKORO_SPEECH_URL: string;
  KOKORO_MODEL: string;
  KOKORO_VOICE: string;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (request.method !== "POST") {
      return new Response("Method not allowed", { status: 405 });
    }

    try {
      if (url.pathname === "/chat") {
        return await handleChat(request, env);
      }

      if (url.pathname === "/tts") {
        return await handleTTS(request, env);
      }

      if (url.pathname === "/transcribe-token") {
        return await handleTranscribeToken(env);
      }
    } catch (error) {
      console.error(`[${url.pathname}] Unhandled error:`, error);
      return new Response(
        JSON.stringify({ error: String(error) }),
        { status: 500, headers: { "content-type": "application/json" } }
      );
    }

    return new Response("Not found", { status: 404 });
  },
};

async function handleChat(request: Request, env: Env): Promise<Response> {
  const body = await request.text();

  const response = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "x-api-key": env.ANTHROPIC_API_KEY,
      "anthropic-version": "2023-06-01",
      "content-type": "application/json",
    },
    body,
  });

  if (!response.ok) {
    const errorBody = await response.text();
    console.error(`[/chat] Anthropic API error ${response.status}: ${errorBody}`);
    return new Response(errorBody, {
      status: response.status,
      headers: { "content-type": "application/json" },
    });
  }

  return new Response(response.body, {
    status: response.status,
    headers: {
      "content-type": response.headers.get("content-type") || "text/event-stream",
      "cache-control": "no-cache",
    },
  });
}

async function handleTranscribeToken(env: Env): Promise<Response> {
  const response = await fetch(
    "https://streaming.assemblyai.com/v3/token?expires_in_seconds=480",
    {
      method: "GET",
      headers: {
        authorization: env.ASSEMBLYAI_API_KEY,
      },
    }
  );

  if (!response.ok) {
    const errorBody = await response.text();
    console.error(`[/transcribe-token] AssemblyAI token error ${response.status}: ${errorBody}`);
    return new Response(errorBody, {
      status: response.status,
      headers: { "content-type": "application/json" },
    });
  }

  const data = await response.text();
  return new Response(data, {
    status: 200,
    headers: { "content-type": "application/json" },
  });
}

async function handleTTS(request: Request, env: Env): Promise<Response> {
  if (env.TTS_PROVIDER === "kokoro") {
    return await handleKokoroTTS(request, env);
  }

  const body = await request.text();
  const voiceId = env.ELEVENLABS_VOICE_ID;

  const response = await fetch(
    `https://api.elevenlabs.io/v1/text-to-speech/${voiceId}`,
    {
      method: "POST",
      headers: {
        "xi-api-key": env.ELEVENLABS_API_KEY,
        "content-type": "application/json",
        accept: "audio/mpeg",
      },
      body,
    }
  );

  if (!response.ok) {
    const errorBody = await response.text();
    console.error(`[/tts] ElevenLabs API error ${response.status}: ${errorBody}`);
    return new Response(errorBody, {
      status: response.status,
      headers: { "content-type": "application/json" },
    });
  }

  return new Response(response.body, {
    status: response.status,
    headers: {
      "content-type": response.headers.get("content-type") || "audio/mpeg",
    },
  });
}

/**
 * Sends the text to the local Kokoro server (mlx-audio's OpenAI-style
 * /v1/audio/speech endpoint) and returns WAV audio. The app sends the
 * same ElevenLabs-shaped body either way, so only the `text` field is used.
 * WAV is requested because mlx-audio needs ffmpeg to produce MP3, and
 * AVAudioPlayer plays WAV just as well.
 */
async function handleKokoroTTS(request: Request, env: Env): Promise<Response> {
  const elevenLabsShapedRequestBody = (await request.json()) as { text?: string };
  const textToSpeak = elevenLabsShapedRequestBody.text ?? "";

  let kokoroResponse: Response;
  try {
    kokoroResponse = await fetch(env.KOKORO_SPEECH_URL, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        model: env.KOKORO_MODEL,
        voice: env.KOKORO_VOICE,
        input: textToSpeak,
        response_format: "wav",
      }),
    });
  } catch (error) {
    const message = `Kokoro server unreachable at ${env.KOKORO_SPEECH_URL}. Start it with tts/start.sh. (${String(error)})`;
    console.error(`[/tts] ${message}`);
    return new Response(JSON.stringify({ error: message }), {
      status: 502,
      headers: { "content-type": "application/json" },
    });
  }

  const audioBytes = await kokoroResponse.arrayBuffer();

  // mlx-audio can answer 200 with an empty body when generation fails,
  // so treat empty audio as an error instead of handing the app nothing to play.
  if (!kokoroResponse.ok || audioBytes.byteLength === 0) {
    const message = `Kokoro returned HTTP ${kokoroResponse.status} with ${audioBytes.byteLength} bytes of audio. Check the tts/start.sh window for errors.`;
    console.error(`[/tts] ${message}`);
    return new Response(JSON.stringify({ error: message }), {
      status: 502,
      headers: { "content-type": "application/json" },
    });
  }

  return new Response(audioBytes, {
    status: 200,
    headers: { "content-type": "audio/wav" },
  });
}
