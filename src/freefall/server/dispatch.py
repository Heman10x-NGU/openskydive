"""Per-run bridge from the streaming planner to an acknowledging client."""

import uuid
from io import BytesIO

from PIL import Image
from ..act.quartz import DryRunBackend
from ..act.executor import Executor, ExecResult
from ..brain.loop import Brain
from ..clock import ActionTiming
from ..commands import MUTATING, POINTER, Command, parse_line
from ..safety.gate import SafetyGate, Verdict, is_sensitive_app


APP_NOT_INSTALLED = "app_not_installed"  # the client's error for an unknown app name


def target(cmd, frame):
    if cmd.verb not in POINTER:
        return None
    a = cmd.args
    return dict(
        x=a.get("x", a.get("x1")),
        y=a.get("y", a.get("y1")),
        display=frame.meta.get("display", 0),
    )


def stale(cmd, frame, latest, now):
    point = target(cmd, frame)
    if not point or latest is frame or now - frame.t <= 1.5:
        return False
    if (frame.width, frame.height, frame.meta.get("display")) != (
        latest.width,
        latest.height,
        latest.meta.get("display"),
    ):
        return True
    if frame.jpeg == latest.jpeg:
        return False
    x, y = point["x"], point["y"]
    u, v = cmd.args.get("x2", x), cmd.args.get("y2", y)
    box = (min(x, u) - 8, min(y, v) - 8, max(x, u) + 9, max(y, v) + 9)

    def pixels(f):
        with Image.open(BytesIO(f.jpeg)) as im:
            return im.crop(box).tobytes()

    return pixels(frame) != pixels(latest)


class WireGate(SafetyGate):
    def __init__(self, session, decider):
        self.s = session
        cfg = session.cfg
        super().__init__(
            decider,
            live=session.mode != "dry-run",
            confirm=self.ask,
            threshold=cfg.risk_threshold,
            timeout_s=cfg.risk_timeout_s,
            mode=cfg.risk_check,
        )

        self.held = session.held

    def _enrich_context(self, cmd):
        """Say what a planner command acts on before the safety checks: the app
        for every verb, plus the cached AX label and role for a click."""
        self._label_from_ax(cmd)
        if not cmd.app:
            cmd.app = self.s.current_app()

    def _label_from_ax(self, cmd):
        if cmd.verb not in {"click", "double"} or cmd.target_label:
            return
        x, y = cmd.args.get("x"), cmd.args.get("y")
        if x is None or y is None:
            return
        elements = getattr(self.s, "last_ax_elements", None) or []
        best = None
        best_area = None
        for el in elements:
            try:
                ex, ey, ew, eh = float(el["x"]), float(el["y"]), float(el["w"]), float(el["h"])
            except (KeyError, TypeError, ValueError):
                continue
            if ew <= 0 or eh <= 0:
                continue
            if ex <= x <= ex + ew and ey <= y <= ey + eh:
                label = next(
                    (str(el[k]).strip() for k in ("title", "label", "placeholder")
                     if isinstance(el.get(k), str) and el[k].strip()),
                    "",
                )
                if not label:
                    continue
                area = ew * eh
                if best is None or area < best_area:
                    best = (label, str(el.get("role") or ""))
                    best_area = area
        if best is not None:
            cmd.target_label, cmd.role = best

    async def assess(self, cmd, frame=None, context=""):
        self._enrich_context(cmd)
        return await super().assess(cmd, frame, context)

    async def ask(self, cmd, verdict):
        s = self.s
        key = uuid.uuid4().hex
        await s.label("Waiting for you")
        label_part = f" [{cmd.target_label}]" if cmd.target_label else ""
        held_part = " (held: " + ", ".join(sorted(self.held)) + ")" if self.held else ""
        approved = await s.request(
            key,
            "confirm.request",
            60,
            confirm_id=key,
            cmd_id=s.cmd_id,
            summary=cmd.raw + label_part + held_part,
            countdown_s=10,
        )
        await s.label("Working")
        return approved is True

    def ordered_verdict(self, cmd, v):
        # Lines of one turn are assessed while the model still writes, so
        # `type` after `open_app "Terminal"` was judged against the old app.
        if v.action == "allow" and cmd.verb == "type":
            for app in (self.s.current_app(), self.s.bound_app):
                if is_sensitive_app(app):
                    return Verdict("confirm", f"typing into sensitive app {app!r}", v.risk, v.decision_ms, v.backend)
        return super().ordered_verdict(cmd, v)

    async def finalize(self, cmd, v):
        v = self.ordered_verdict(cmd, v)
        s = self.s
        await s.emit(
            "computer.safety.finished",
            cmd_id=s.cmd_id,
            outcome="block" if v.action == "deny" else v.action,
            risk=v.risk,
            reason=v.reason,
        )
        return await super().finalize(cmd, v)


class DryRunOnly(ValueError):
    """A scripted (fake:) planner asked to act outside dry-run."""

    MESSAGE = ("The Demo model is scripted and runs in dry-run only. "
               "Switch to Dry-run, or pick a real model for Background or Drive.")

    def __init__(self, message: str = MESSAGE):
        super().__init__(message)


SCRIPTED_VENDORS = {"fake"}


def scripted(spec: str | None) -> bool:
    """True for providers that replay a fixed script instead of looking at the screen."""
    return (spec or "").partition(":")[0].strip().lower() in SCRIPTED_VENDORS


class WireSink(Executor):
    def __init__(self, session, scripted=False):
        super().__init__(DryRunBackend(), session.clock)
        self.s = session
        # Set when a scripted planner drives this sink: its lines never leave dry-run.
        self.scripted = scripted

    async def execute(self, cmd, frame):
        s = self.s
        if self.scripted and not s.scripted_ok(s.mode):
            return ExecResult(cmd, error="dry_run_only")
        if cmd.verb == "say":
            await s.emit("say", text=cmd.args["text"])
        if cmd.verb == "box":
            payload = dict(
                kind="box",
                shape="rect",
                rect=[cmd.args["x"], cmd.args["y"], cmd.args["w"], cmd.args["h"]],
                params={k: cmd.args[k] for k in ("x", "y", "w", "h")},
                color="#4285ff",
                ttl_ms=2500,
            )
            if cmd.args.get("text"):
                payload["text"] = cmd.args["text"]
            await s.emit("ink.draw", **payload)
            return ExecResult(cmd, posted_t=s.clock.now())
        if cmd.verb == "label":
            await s.emit(
                "ink.draw",
                kind="label",
                shape="label",
                point=[cmd.args["x"], cmd.args["y"]],
                params={"x": cmd.args["x"], "y": cmd.args["y"]},
                text=cmd.args["text"],
                color="#4285ff",
                ttl_ms=2500,
            )
            return ExecResult(cmd, posted_t=s.clock.now())
        if cmd.verb in ("task", "note"):
            await s.publish_tasks()
        if s.local:
            return await super().execute(cmd, frame)
        s.validate_mode(s.mode)
        if frame is not None and stale(cmd, frame, s.ring.newest(), s.clock.now()):
            return ExecResult(cmd, error="stale_target")
        if cmd.verb == "inspect":
            await s.emit(
                "ink.draw", shape="rect", params=cmd.args, color="#4285ff", ttl_ms=1200
            )
        seq = frame.seq if frame is not None else 0
        item = dict(
            cmd_id=s.cmd_id,
            line=cmd.raw,
            seq=seq,
            frame_seq=seq,
            mode=s.mode,
        )
        if getattr(s, "bound_pid", None) is not None:
            item["pid"] = s.bound_pid
        if frame is not None and (point := target(cmd, frame)):
            item["target"] = point
        elif cmd.verb in POINTER and "x" in cmd.args and "y" in cmd.args:
            item["target"] = dict(x=cmd.args["x"], y=cmd.args["y"], display=s.display)
        await s.label("Working")
        reply = await s.request(s.cmd_id, "computer.commands", 30, cmds=[item])
        if not reply or reply.get("ok") is not True:
            return ExecResult(
                cmd, error=(reply or {}).get("error") or "no acknowledgement"
            )
        if cmd.verb == "open_app":
            s.app_opened(cmd.args["app"])
        if cmd.verb in MUTATING:
            s.acted.append((s.clock.now(), cmd.verb, cmd.raw))
        return ExecResult(cmd, posted_t=s.clock.now())


class SessionBrain(Brain):
    async def _dispatch(self, cmd, timing, frame, assessment=None):
        if cmd.verb == "point":
            # Not sent to the client: the pointer lane returns lines, and each
            # one comes back through this method (cmd id, gate, client ack).
            return await Brain._dispatch(self, cmd, timing, frame, assessment)
        s = self.executor.s
        if self.interrupted.is_set() or self.killswitch.stopped:
            if assessment:
                assessment.cancel()
            return
        if not s.local:
            self.executor.held.keys = list(s.state.get("held", []))
        s.serial += 1
        s.cmd_id = f"c_{s.serial:012d}"
        await s.emit("computer.safety.started", cmd_id=s.cmd_id)
        await super()._dispatch(cmd, timing, frame, assessment)
        timing.extra["cmd_id"] = s.cmd_id
        await self.report(timing)
        error = timing.extra.get("error")
        if error or timing.extra.get("verdict") == "deny":
            self._done_summary = None
            self.interrupt("command rejected")
            if error == "stale_target":
                if not await s.ring.wait_for(lambda f: f.seq > frame.seq, 5):
                    self.killswitch.trigger("no fresh frame")
            elif error != APP_NOT_INSTALLED:  # for that one the next turn finds another way
                self.killswitch.trigger("command failed or denied")

    async def report(self, timing):
        c = timing.clocks()
        await self.executor.s.emit(
            "clock.report",
            cmd_id=timing.extra["cmd_id"],
            obs=c["observation"],
            net=c["transport"],
            inf=c["inference"],
            line=c["line"],
            disp=c["dispatch"],
            app=c["app_response"],
            fb=c["feedback"],
        )

    async def report_updates(self):
        """Re-send clocks that gained app response or feedback since."""
        for t in self.timings:
            if t.app_response_t is not None and t.extra.get("reported") != (
                t.app_response_t,
                t.feedback_t,
            ):
                await self.report(t)
                t.extra["reported"] = (t.app_response_t, t.feedback_t)

    async def _turn(self, turn):
        await self.executor.s.refresh_ax()
        result = await super()._turn(turn)
        await self.report_updates()
        return result

    async def run(self, task):
        result = await super().run(task)
        await self.report_updates()
        return result

    async def raw(self, lines):
        frame = self.ring.newest()
        if not frame or not lines:
            raise ValueError("need a frame and at least one command")
        commands = [
            parse_line(line, width=frame.width, height=frame.height) for line in lines
        ]
        if any(
            not isinstance(c, Command) or "\n" in line or "\r" in line
            for c, line in zip(commands, lines)
        ):
            raise ValueError("invalid command batch")
        self.task = "Direct commands"
        for i, cmd in enumerate(commands, 1):
            t = self.clock.now()
            await self._dispatch(
                cmd, ActionTiming(1, i, cmd.raw, frame.t, t, t, t, t), frame
            )
            if self.interrupted.is_set() or self.timings[-1].extra["verdict"] == "deny":
                break
        return self.confirmed
