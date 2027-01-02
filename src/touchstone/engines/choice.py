"""Hands each session to the program of the model that was chosen for its role."""

from dataclasses import replace

from touchstone import choices, providers
from touchstone.config import Config, Model, Models
from touchstone.engines import Engine, Session
from touchstone.engines.claude import Claude
from touchstone.engines.codex import Codex
from touchstone.engines.gemini import Gemini
from touchstone.engines.grok import Grok
from touchstone.toolbox import Desk


class Engines:
    def __init__(self, config: Config) -> None:
        self._config = config

    def session(self, instructions: str, task: str, desk: Desk) -> Session:
        # Read each time: a service runs for weeks, and the choice may be a minute old.
        models = choices.applied(self._config).model
        chosen, spare = models.of(desk.role), models.spare
        done = self._run(models, chosen, instructions, task, desk)
        # One that had begun to work may have left half a change, which only waiting keeps.
        if done.exhausted and not done.calls and spare and spare.provider != chosen.provider:
            return self._run(models, spare, instructions, task, desk)
        return done

    def _run(
        self, models: Models, model: Model, instructions: str, task: str, desk: Desk
    ) -> Session:
        if model.provider != "claude" and (full := self._full(models, model.provider)):
            return Session(failure=full, model=model.name, exhausted=True)
        mine = models.model_copy(update={desk.role: model})
        done = self._engine(model, mine).session(instructions, task, desk)
        return replace(done, provider=model.provider)

    @staticmethod
    def _engine(model: Model, models: Models) -> Engine:
        match model.provider:
            case "codex":
                return Codex(models)
            case "gemini":
                return Gemini(models)
            case "grok":
                return Grok(models)
        return Claude(models, choices.home())

    @staticmethod
    def _full(models: Models, provider: str) -> str:
        """These say nothing of it during a session, as `claude` does, and are asked before.

        One that does not say it gets no work: the limit is the owner's, and nobody could
        tell whether it is reached.
        """
        window = providers.most_used(provider)
        if window is None:
            return f"the {provider} CLI does not say how much of the subscription is left"
        if window.used < models.max_usage:
            return ""
        return f"{window.used:.0%} of the {provider} subscription window is used ({window.name})"
