#!/usr/bin/env python3
"""Writes the dictation eval's STT-3.7 transcripts (stt37.py's output) the
way the app does since the move to AssemblyAI: the app's own PromptV1 in
its transcript mode (built by eval/promptdump, with the Dictionary, place,
field and screen text as run.py sets them) goes to one LLM Gateway chat
completion, which answers {"text": ...}.

Writes results/<label>.json in run.py's format, so score.py scores it.
Each result's "seconds" is the realtime tail (last audio to final
transcript) plus the writer call, the part of key-up to insertion that
the model calls take. usage carries the gateway's token counts and the cost
of the writer call and of the realtime session, in USD.

Usage: writer.py LABEL --stt STT_LABEL --model MODEL [--effort none|low] [--rounds 2] [--via gateway|openrouter]
Needs ASSEMBLYAI_API_KEY with a funded balance (the gateway is not covered by the free
credit), or OPENROUTER_API_KEY with --via openrouter for the same model elsewhere.
"""
import argparse
import concurrent.futures
import json
import os
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

from run import dictation_text

HERE = Path(__file__).parent
GATEWAY = "https://llm-gateway.assemblyai.com/v1/chat/completions"
OPENROUTER = "https://openrouter.ai/api/v1/chat/completions"
# USD per million tokens (in, cached in, out), llm-gateway.assemblyai.com/v1/models, read 2026-11-28.
PRICES = {"gpt-6-luna": (0.10, 0.01, 0.50), "gemini-3.5-flash-lite": (0.30, 0.03, 2.50),
          "gemini-3.8-flash": (0.75, 0.075, 3.75), "claude-haiku-5-5": (0.10, 0.01, 0.50),
          "gemma-4-31b": (0.14, 0.14, 0.40), "gemini-2.5-flash-lite": (0.10, 0.01, 0.40)}
REALTIME_PER_HOUR = 0.30
SCHEMA = {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"],
          "additionalProperties": False}


def request_for(case: dict, spec: dict, transcript: str) -> dict:
    request = {"vocabulary": spec["dictionary"], "app": spec["screen"]["app"], "window": spec["screen"]["window"],
               "screenText": ["\n".join([spec["screen"]["window"]] + spec["screen"]["lines"])],
               "transcript": transcript}
    for source in (spec, case):
        for key in ("spelling", "spellings", "vocabulary", "terms", "customRules", "outputScript", "screenText",
                    "before", "after", "kind", "page", "app", "window"):
            if key in source:
                request[key] = source[key]
    return request


def total_usd(costs) -> float | None:
    total = 0.0
    for cost in costs:
        if cost is None:
            return None
        total += cost
    return total


def cost_label(costs) -> str:
    total = total_usd(costs)
    return "cost unknown" if total is None else f"${total:.4f}"


def dump(promptdump: str, request: dict) -> str:
    return subprocess.run([promptdump], input=json.dumps(request).encode(), capture_output=True, check=True).stdout.decode()


def post(promptdump: str, request: dict, usage: dict) -> dict:
    """Replay the complete reply so the app sees the same line start and context as the gate."""
    return json.loads(dump(promptdump, dict(request, reply=usage["content"], firstReply=usage.get("first_reply"),
                                            asHeard=usage.get("as_heard", False))))


def written(promptdump: str, request: dict, model: str, prompt_from: str | None = None) -> tuple[str, float, dict]:
    """Apply the app's writer gate and wait out the gateway's per-minute limit."""
    def ask(req: dict, deadline: float | None = None) -> tuple[str, float, dict]:
        prompt = dump(prompt_from or promptdump, req)
        for attempt in range(6):
            try:
                return call(prompt, model, "none" if model.startswith("gpt-6") else None, "gateway", deadline)
            except RuntimeError as error:
                if not str(error).startswith("429") or attempt == 5 or deadline is not None:
                    raise
                time.sleep(20)

    return gated(promptdump, request, ask(request), ask)


def gated(promptdump: str, request: dict, first: tuple[str, float, dict], ask) -> tuple[str, float, dict]:
    r"""Offline checks with the built promptdump: python3 -m doctest eval/dictation/writer.py

    >>> binary = os.getenv('PROMPTDUMP', str(HERE.parent / 'promptdump' / 'promptdump'))
    >>> def reply(text):
    ...     return text, 0, dict(content=json.dumps({'text': text}), writer_usd=0)
    >>> def replay(request, text, retry=None):
    ...     calls = []
    ...     def ask(fieldless, deadline):
    ...         calls.append(fieldless)
    ...         return reply(retry)
    ...     _, _, usage = gated(binary, request, reply(text), ask)
    ...     assert calls == ([] if retry is None else [{k:v for k,v in request.items() if k not in ('before','after')}])
    ...     result = post(binary, request, usage)
    ...     return result['text'], result['start'], usage.get('as_heard', False)
    >>> replay(dict(transcript='Ask Smith, with a Y.', spellings=[['Smith', 'Jones']]), 'Ask Smyth.')
    ('Ask Smyth.', 'same line', False)
    >>> replay(dict(transcript='Ask Stacy to review it at nine.', vocabulary=['Stacey']), 'Ask Stacey to review it at 9.')
    ('Ask Stacey to review it at 9.', 'same line', False)
    >>> replay(dict(transcript='Choose Priya, I mean Arun.'), 'Choose Arun.')
    ('Choose Priya, I mean Arun.', 'same line', True)
    >>> replay(dict(transcript='Choose Priya, I mean Arun.'), 'Arun.')
    ('Choose Priya, I mean Arun.', 'same line', True)
    >>> replay(dict(transcript='Ask Priya, I mean Arun to review it.'), 'Ask Arun to review it.')
    ('Ask Arun to review it.', 'same line', False)
    >>> chapter = dict(transcript='Ask Priya, I mean Arun to read chapter one point two.')
    >>> replay(chapter, 'Ask Arun to read chapter 1.2.')
    ('Ask Arun to read chapter 1.2.', 'same line', False)
    >>> replay(chapter, 'Ask Arun to read chapter 1.02.')
    ('Ask Arun to read chapter one point two.', 'same line', True)
    >>> amount = dict(transcript='Ask Priya, I mean Arun to bring three hundred and five dollars.', before='Draft.')
    >>> replay(amount, 'Ask Arun to bring $305.')
    ('Ask Arun to bring $305.', 'same line', False)
    >>> replay(amount, 'Ask Arun to bring $350.')
    ('Ask Arun to bring three hundred and five dollars.', 'same line', True)
    >>> replay(dict(transcript='Ask Priya, I mean Arun to bring six hundred Indian rupees.'), 'Ask Arun to bring ₹600.')
    ('Ask Arun to bring ₹600.', 'same line', False)
    >>> replay(dict(transcript='Ask Priya, I mean Arun to bring nine pounds fifty.'), 'Ask Arun to bring £9.50.')
    ('Ask Arun to bring £9.50.', 'same line', False)
    >>> replay(dict(transcript='Ask Priya, I mean Arun to send nine files. New line. Check them.'), 'Ask Arun to send 9 files.\nCheck them.')
    ('Ask Arun to send 9 files.\nCheck them.', 'same line', False)
    >>> measure = dict(transcript='Ask Priya, I mean Arun to bring five milligrams.')
    >>> replay(measure, 'Ask Arun to bring 5mg.')
    ('Ask Arun to bring 5mg.', 'same line', False)
    >>> replay(measure, 'Ask Arun to bring 5g.')
    ('Ask Arun to bring five milligrams.', 'same line', True)
    >>> agreement = dict(transcript='Ask Priya, I mean Arun to check if this tests fails.')
    >>> replay(agreement, 'Ask Arun to check if these tests fail.')
    ('Ask Arun to check if these tests fail.', 'same line', False)
    >>> replay(agreement, 'Ask Arun to check if these tests pass.')
    ('Ask Arun to check if this tests fails.', 'same line', True)
    >>> replay(dict(transcript='Budget: Twelve dollars.'), 'Budget: $12.')
    ('Budget: $12.', 'same line', False)
    >>> replay(dict(transcript='Ask doctor Patel to review it.'), 'Ask Dr. Patel to review it.')
    ('Ask Dr. Patel to review it.', 'same line', False)
    >>> replay(dict(transcript='Ask Priya, I mean Arun.', before='We should'), 'ask Arun.')
    ('ask Arun.', 'same line', False)
    >>> litres = dict(transcript='Ask Priya, I mean Arun to bring five litres.')
    >>> replay(litres, 'Ask Arun to bring 5 L.')
    ('Ask Arun to bring 5 L.', 'same line', False)
    >>> replay(litres, 'Ask Arun to bring 5, L.')
    ('Ask Arun to bring five litres.', 'same line', True)
    >>> dump(binary, dict(tidy='Hi Priya, New paragraph. Send it.')).splitlines()
    ['Hi Priya.', '', 'Send it.']
    >>> replay(dict(transcript='Hi Priya, New line. Send it.'), 'Hi Priya.\nSend it.')
    ('Hi Priya.\nSend it.', 'same line', False)
    >>> replay(dict(transcript='Hi Priya, Exclamation mark. Send it.'), 'Hi Priya! Send it.')
    ('Hi Priya! Send it.', 'same line', False)
    >>> replay(dict(transcript='Ask Dr. Priya, I mean Patel.'), 'Ask Patel.')
    ('Ask Dr. Patel.', 'same line', True)
    >>> replay(dict(transcript='Budget: A hundred dollars.'), 'Budget: $100.')
    ('Budget: $100.', 'same line', False)
    >>> replay(dict(transcript='Build is green.', before='Subject: The deck'), 'The build is green.')
    ('The build is green.', 'same line', False)
    >>> replay(dict(transcript='Priya Shah, I mean Arun.'), 'Priya Arun.')
    ('Priya Shah, I mean Arun.', 'same line', True)
    >>> replay(dict(transcript='Rahul Priya, I mean Arun.'), 'Rahul Arun.')
    ('Rahul Priya, I mean Arun.', 'same line', True)
    >>> mail = dict(transcript='Hi Priya, the deck looks good.', before='Hi Priya,', kind='document')
    >>> replay(mail, 'The deck looks good.')
    ('The deck looks good.', 'new paragraph', False)
    >>> replay(mail, 'The deck looks good to Morgan.')
    ('The deck looks good.', 'new paragraph', True)
    >>> dump(binary, dict(tidy='Select Priya Shah, I mean Arun.'))
    'Select Priya Shah, I mean Arun.'
    >>> dump(binary, dict(tidy='Ask Priya Shah, I mean Arun.'))
    'Ask Arun.'
    >>> replay(dict(transcript='Set the value to NaN, I mean -5.'), 'Set the value to 5.')
    ('Set the value to -5.', 'same line', True)
    >>> replay(dict(transcript='Set the value to NaN, I mean -5.'), 'Set the value to -5.')
    ('Set the value to -5.', 'same line', False)
    >>> replay(dict(transcript='Ask Smyth, with a Y, to review.', terms=['Smith'], spellings=[['Smyth', 'Smith']]), 'Ask her to review.')
    ('Ask Smyth, with a Y, to review.', 'same line', True)
    >>> quoted = "The exact wording was 'Ask Priya, I mean Arun.'"
    >>> replay(dict(transcript=quoted), "The exact wording was 'Ask Arun.'") == (quoted, 'same line', True)
    True
    >>> replay(dict(transcript='завтра утром встретимся около новой школы вместе', before='Draft.', outputScript='roman'),
    ...        'zavtra utrom vstretimsya okolo novoy shkoly vmeste')
    ('zavtra utrom vstretimsya okolo novoy shkoly vmeste', 'same line', False)
    >>> request = dict(transcript='Please reply to this email saying yes.', before='Hi Sam,', after='')
    >>> replay(request, '\n\nYes.', request['transcript'])
    ('Please reply to this email saying yes.', 'new paragraph', False)
    >>> replay(request, 'Yes.', 'Yes.')
    ('Please reply to this email saying yes.', 'same line', True)
    >>> replay(dict(transcript='Send it to Devika, I mean Arun.'), 'Send it to her.')
    ('Send it to Arun.', 'same line', True)
    >>> replay(dict(transcript='May sent the deck.', before='Hi May, thanks for the draft.'), 'She sent the deck.')
    ('May sent the deck.', 'same line', True)
    >>> replay(dict(transcript='Ask Priya, I mean Arun to call at two oh five p m.'), 'Ask Arun to call at 2:05 PM.')
    ('Ask Arun to call at 2:05 PM.', 'same line', False)
    >>> split = dict(transcript='Ask Priya Shah to review it.', before='Ask Priya', terms=['Priya Shah'])
    >>> replay(split, 'Shah to review it.')
    ('Shah to review it.', 'same line', False)
    >>> replay(split, 'Ask her to review it.')
    ('Shah to review it.', 'same line', True)
    >>> review = dict(transcript='Ask Priya to review it.', before='Ask Priya', customRules='Start each dictation on a new line.')
    >>> replay(review, '\nto review it.')
    ('to review it.', 'same line', True)
    >>> replay(review, 'to review it.')
    ('to review it.', 'same line', False)
    >>> replay(dict(transcript='Open Web and ask web with two Bs for it. Scratch that, ask Sam.', screenText=['webb']), 'Ask Sam.')
    ('Open Web and ask webb for it. Scratch that, ask Sam.', 'same line', True)
    >>> [dump(binary, dict(transcript='Ask Priya.', decision=reply(text)[2]['content'])) for text in ('', '  ', '<<NO_SPEECH>>')]
    ['invalid', 'invalid', 'keep']
    >>> def same_field(req):
    ...     return reply(req['transcript'] if req == request else 'Yes.')
    >>> [gated(binary, request, ('', 1, dict(content=bad, writer_usd=0.02)), same_field)[2].get('as_heard', False)
    ...  for bad in ('malformed', reply(' ')[2]['content'])]
    [False, False]
    >>> from unittest.mock import patch
    >>> with patch('time.monotonic', side_effect=[10, 10, 19]):
    ...     _, elapsed, usage = gated(binary, request, reply('Yes.'), lambda *_: ('late', 9, dict(content='late', writer_usd=0.01)))
    >>> elapsed, usage['as_heard'], usage['writer_usd']
    (8, True, 0.01)
    >>> def timeout(*_): raise TimeoutError()
    >>> cost_label([gated(binary, request, reply('Yes.'), timeout)[2]['writer_usd']])
    'cost unknown'
    """
    text, seconds, usage = first
    # windows.py --as-main runs the historical binary. Each version ignores
    # the other request key, so the baseline still uses its own gate.
    decision = dump(promptdump, dict(request, decision=usage["content"], again=usage["content"]))
    if decision == "invalid":
        started = time.monotonic()
        try:
            text, elapsed, second = ask(request)
        except (OSError, RuntimeError, ValueError):
            seconds += time.monotonic() - started
            usage = dict(usage, writer_usd=None)
            decision = "tidy"
        else:
            seconds += elapsed
            usage = dict(second, writer_usd=total_usd([usage["writer_usd"], second["writer_usd"]]))
            decision = dump(promptdump, dict(request, decision=usage["content"]))
            if decision == "invalid":
                decision = "tidy"
    if decision in ("0", "1"):
        decision = "retry" if request.get("before") and decision == "1" else "keep"
    if decision == "keep":
        return text, seconds, usage
    fallback = None
    if decision == "retry":
        fieldless = {k: v for k, v in request.items() if k not in ("before", "after")}
        started = time.monotonic()
        deadline = started + 8
        # Select Tidy at the deadline even if a socket keeps receiving bytes.
        # Join the call for accounting before releasing this worker's slot.
        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            pending = pool.submit(ask, fieldless, deadline)
            done, _ = concurrent.futures.wait([pending], timeout=deadline - time.monotonic())
            finished = time.monotonic()
            if not done or finished > deadline:
                fallback = dump(promptdump, dict(request, tidy=request.get("transcript", "")))
            try:
                text2, _, usage2 = pending.result()
            except Exception:
                text2, usage2 = "", {"content": "", "writer_usd": None}
        seconds += min(finished, deadline) - started
        cost = total_usd([usage["writer_usd"], usage2["writer_usd"]])
        if fallback is None and usage2["content"] and dump(promptdump, dict(
                request, accepted=usage2["content"], firstReply=usage["content"])) == "1":
            return text2, seconds, dict(usage2, writer_usd=cost, asked_again=True, first_reply=usage["content"])
        usage = dict(usage, writer_usd=cost, asked_again=True, first_usd=usage["writer_usd"], retry_usd=usage2["writer_usd"])
    elif decision != "tidy":
        raise ValueError("Unknown gate decision. Rebuild eval/promptdump.")
    if fallback is None:
        fallback = dump(promptdump, dict(request, tidy=request.get("transcript", "")))
    return fallback, seconds, dict(usage, content=json.dumps({"text": fallback}), as_heard=True)


def call(prompt: str, model: str, effort: str | None, via: str, deadline: float | None = None) -> tuple[str, float, dict]:
    """The writer's text, the call's seconds, and its usage with its cost and
    the whole reply ("content")."""
    body = {"model": model, "messages": [{"role": "user", "content": prompt}], "max_tokens": 4000,
            "response_format": {"type": "json_schema", "json_schema": {"name": "dictation", "strict": True,
                                                                        "schema": SCHEMA}}}
    if via == "openrouter":
        # The same model and request through OpenRouter, for when the gateway
        # is not funded; it reports each call's charge in usage.cost.
        vendor = "google" if model.startswith("gemini") else "openai"
        body["model"] = model if "/" in model else f"{vendor}/{model}"
        body["usage"] = {"include": True}
        if effort:
            body["reasoning"] = {"effort": effort}
        req = urllib.request.Request(OPENROUTER, data=json.dumps(body).encode(), headers={
            "Authorization": f"Bearer {os.environ['OPENROUTER_API_KEY']}", "Content-Type": "application/json"})
    else:
        if effort:
            body["reasoning_effort"] = effort
        req = urllib.request.Request(GATEWAY, data=json.dumps(body).encode(), headers={
            "Authorization": os.environ["ASSEMBLYAI_API_KEY"], "Content-Type": "application/json"})
    for attempt in range(3):
        start = time.monotonic()
        timeout = 60 if deadline is None else deadline - start
        if timeout <= 0:
            raise TimeoutError("Writer retry deadline expired")
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                reply = json.loads(r.read())
            break
        except urllib.error.HTTPError as e:
            detail = e.read().decode()[:300]
            if e.code != 429 and e.code < 500 or attempt == 2 or (deadline is not None and time.monotonic() + 5 >= deadline):
                raise RuntimeError(f"{e.code} {detail}") from None
            time.sleep(5)
    seconds = time.monotonic() - start
    content = reply["choices"][0]["message"]["content"]
    # As PromptV1.dictationText: the answer is the last {"text": ...} object
    # that ends the reply (a model can repeat it, or write working before it).
    text = dictation_text(content)
    if text is None:
        text = content  # scored as written: a reply that is not the object is a miss the app would retry
    usage = reply.get("usage", {})
    cached = (usage.get("prompt_tokens_details") or {}).get("cached_tokens", 0)
    price_in, price_cached, price_out = PRICES[model.split("/")[-1]]
    cost = ((usage.get("prompt_tokens", 0) - cached) * price_in + cached * price_cached
            + usage.get("completion_tokens", 0) * price_out) / 1e6
    if "cost" in usage:
        cost = usage["cost"]
    elif "prompt_tokens" not in usage or "completion_tokens" not in usage:
        cost = None
    return ("" if "<<NO_SPEECH>>" in text else text.strip()), seconds, dict(usage, writer_usd=cost, content=content)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("label")
    ap.add_argument("--stt", required=True)
    ap.add_argument("--model", required=True)
    ap.add_argument("--effort")
    ap.add_argument("--via", choices=["gateway", "openrouter"], default="gateway")
    ap.add_argument("--rounds", type=int, default=2)
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--skip", nargs="*", default=[], help="case id prefixes to leave out, such as ml_ta")
    ap.add_argument("--promptdump", default=str(HERE.parent / "promptdump" / "promptdump"))
    args = ap.parse_args()
    spec = json.loads((HERE / "cases.json").read_text())
    stt = {r["id"]: r for r in json.loads((HERE / "results" / f"{args.stt}.stt.json").read_text())["results"]}
    cases = [c for c in spec["cases"] if c["id"] in stt and not c["id"].startswith(tuple(args.skip) or ("\0",))]
    jobs = [(r, c, request_for(c, spec, stt[c["id"]]["transcript"]))
            for r in range(args.rounds) for c in cases]
    prompt_chars = len(dump(args.promptdump, jobs[0][2]))
    print(f"{len(jobs)} calls on {args.model}, prompt {prompt_chars} chars")
    out = HERE / "results" / f"{args.label}.json"
    results, failed = [], []

    def run(job):
        round_, case, request = job
        s = stt[case["id"]]

        def ask(req, deadline=None):
            return call(dump(args.promptdump, req), args.model, args.effort, args.via, deadline)

        first = ask(request)
        _, seconds, usage = gated(args.promptdump, request, first, ask)
        text = post(args.promptdump, request, usage)["text"]
        usage["realtime_usd"] = (s.get("session_seconds") or 0) / 3600 * REALTIME_PER_HOUR
        print(f"{case['id']:<18} r{round_} {seconds:5.2f}s  {text[:80]}", flush=True)
        return {"id": case["id"], "round": round_, "output": text, "seconds": round((s["tail"] or 0) + seconds, 3),
                "writer_seconds": round(seconds, 3), "transcript": s["transcript"], "usage": usage}

    with concurrent.futures.ThreadPoolExecutor(args.workers) as pool:
        futures = {pool.submit(run, job): job for job in jobs}
        for future in concurrent.futures.as_completed(futures):
            round_, case, _ = futures[future]
            try:
                results.append(future.result())
            except Exception as error:  # noqa: BLE001 - recorded per call
                failed.append({"id": case["id"], "round": round_, "error": str(error)})
                print(f"{case['id']:<18} r{round_} FAILED {error}", flush=True)
    results.sort(key=lambda r: (r["round"], r["id"]))
    costs = [r["usage"]["writer_usd"] for r in results]
    out.write_text(json.dumps({"label": args.label, "model": f"{args.stt}+{args.model}", "prompt_chars": prompt_chars,
                               "screenshots": 1, "complete": not failed, "failed": failed, "writer_usd": total_usd(costs),
                               "results": results}, indent=1, ensure_ascii=False))
    print(f"wrote {out}: {len(results)} calls, {len(failed)} failed, writer {cost_label(costs)}")


if __name__ == "__main__":
    main()
