"""One problem's conversation: runs, follow-ups, second opinions, verify, fallback.

Independent of the UI: it reports everything through a thread-safe sink(event).
Only one run is active at a time; starting another cancels the one in progress.
"""
import threading

from . import answers, backends

FIRST_PROMPT = "Solve the problem in this screenshot."


class Engine:
    def __init__(self, cfg, sink):
        self.cfg, self.sink = cfg, sink
        self.turns = []          # the main conversation
        self.primary = None      # {text, model}: the answer second opinions are compared with
        self.seq = 0
        self.verify = False
        self._cancel = None
        self._thread = None
        self._lock = threading.Lock()

    # --- what the UI can ask for ----------------------------------------
    def new_problem(self, image, model):
        self.stop()
        self.turns = [{"role": "user", "text": FIRST_PROMPT, "image": image}]
        self.primary = None
        self._start(model, "answer", self.turns, record=True)

    def rerun(self, model):
        if not self.turns:
            return
        self.stop()
        self.turns = self.turns[:1]
        self.primary = None
        self._start(model, "answer", self.turns, record=True)

    def followup(self, text, model):
        text = text.strip()
        if not text or not self.turns:
            return
        if len(self.turns) == 1:     # checked first, so this doesn't cancel the answer being written
            self.sink({"ev": "notice", "text": "Wait for the first answer before asking a follow-up."})
            return
        self.stop()
        if self.turns[-1]["role"] == "user":
            self.turns.pop()         # the previous follow-up never got an answer
        self.turns.append({"role": "user", "text": text})
        self._start(model, "followup", self.turns, record=True, user_text=text)

    def second_opinion(self, model):
        if not self.turns or not self.primary:
            return
        self.stop()
        self._start(model, "second", self.turns[:1], record=False)

    def stop(self):
        with self._lock:
            cancel, thread = self._cancel, self._thread
        if cancel:
            cancel.set()
        if thread and thread is not threading.current_thread():
            thread.join(timeout=0.5)   # a cancelled run can't record anything, so no long wait

    def wait(self):
        with self._lock:
            thread = self._thread
        if thread:
            thread.join()

    def busy(self):
        with self._lock:
            return bool(self._thread and self._thread.is_alive())

    # --- what the copy buttons read -------------------------------------
    def final_answer(self):
        """The newest answer in the conversation, never an older one that happens to be boxed."""
        last = next((t for t in reversed(self.turns) if t["role"] == "assistant"), None)
        return answers.final_answer(last["text"]) if last else ""

    def full_solution(self):
        parts = []
        for i, turn in enumerate(self.turns):
            if turn["role"] == "assistant":
                parts.append(turn["text"].strip())
            elif i > 0:
                parts.append(f"> **Follow-up:** {turn['text']}")
        return "\n\n".join(parts)

    # --- internals ------------------------------------------------------
    def _start(self, model, kind, turns, record, user_text=None):
        cancel = backends.Cancel()
        thread = threading.Thread(target=self._work, args=(model, kind, list(turns), record, user_text, cancel), daemon=True)
        with self._lock:
            self._cancel, self._thread = cancel, thread
        thread.start()

    def _chain(self, model):
        chain = [model]
        fallback = self.cfg["fallback"]
        if self.cfg["models"][model]["kind"] == "local" and fallback.get("enabled"):
            chain += [m for m in fallback.get("order", []) if m in self.cfg["models"] and m != model]
        return chain

    def _work(self, model, kind, turns, record, user_text, cancel):
        result = self._run_one(model, kind, turns, user_text, cancel)
        if result is None:
            return
        if record:
            self.turns.append({"role": "assistant", "text": result["text"]})
            if kind == "answer":
                self.primary = {"text": result["text"], "model": result["meta"]["backend"], "label": result["meta"]["label"]}
        if kind == "second":
            self._emit_comparison(result, "second")
        if kind == "answer" and self.verify and not cancel.is_set():
            chosen = self.cfg["general"].get("verify_with", "same")
            other = result["meta"]["backend"] if chosen == "same" or chosen not in self.cfg["models"] else chosen
            second = self._run_one(other, "verify", turns[:1], None, cancel)
            if second:
                self._emit_comparison(second, "verify")

    def _run_one(self, model, kind, turns, user_text, cancel):
        self.seq += 1
        run = self.seq
        entry = self.cfg["models"][model]
        emit = lambda ev: self.sink({**ev, "run": run})
        emit({"ev": "run_start", "kind": kind, "model": model, "label": entry.get("label", model),
              "cloud": entry["kind"] != "local", "notice": entry.get("notice", ""), "user_text": user_text})
        chain = self._chain(model)
        for i, key in enumerate(chain):
            try:
                result = backends.make(key, self.cfg).run(turns, emit, cancel)
            except backends.Cancelled:
                emit({"ev": "run_cancelled"})
                return None
            except backends.BackendError as e:
                if cancel.is_set():
                    emit({"ev": "run_cancelled"})
                    return None
                if i + 1 < len(chain):
                    next_key = chain[i + 1]
                    nxt = self.cfg["models"][next_key]
                    emit({"ev": "fallback", "from": self.cfg["models"][key].get("label", key), "to": next_key,
                          "label": nxt.get("label", next_key), "reason": str(e),
                          "cloud": nxt["kind"] != "local", "notice": nxt.get("notice", "")})
                    continue
                emit({"ev": "run_error", "message": str(e)})
                return None
            except Exception as e:  # a bug shouldn't leave the popup spinning forever
                emit({"ev": "run_error", "message": f"Internal error: {type(e).__name__}: {e}"})
                return None
            emit({"ev": "run_end", "meta": result["meta"], "final": answers.final_answer(result["text"]), "text": result["text"]})
            return result
        return None

    def _emit_comparison(self, result, kind):
        if not self.primary:
            return
        verdict = answers.compare(self.primary["text"], result["text"])
        self.sink({"ev": "comparison", "kind": kind, "agree": verdict["agree"], "a": verdict["a"], "b": verdict["b"],
                   "label_a": self.primary["label"], "label_b": result["meta"]["label"]})
