"""Spans for runs, steps, model sessions and tool calls.

They follow OpenTelemetry's conventions for generative AI and go wherever
`OTEL_EXPORTER_OTLP_ENDPOINT` points, such as Langfuse, Grafana or Jaeger.
Without it they cost nothing. Spans carry names, sizes and outcomes, never the
text of a prompt, a file or an answer.
"""

import os
from collections.abc import Iterator
from contextlib import contextmanager

from opentelemetry import trace
from opentelemetry.trace import Span, Status, StatusCode

from touchstone.journal import Step

ENDPOINT = ("OTEL_EXPORTER_OTLP_ENDPOINT", "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT")
_NANO = 1_000_000_000


def start() -> None:
    """Send spans out, if the environment says where to."""
    if not any(os.environ.get(name) for name in ENDPOINT):
        return
    try:
        from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
    except ImportError:
        raise RuntimeError(
            "sending traces needs the extra: pip install 'touchstone-agent[otlp]'"
        ) from None
    from opentelemetry.sdk.resources import Resource
    from opentelemetry.sdk.trace import TracerProvider
    from opentelemetry.sdk.trace.export import BatchSpanProcessor

    provider = TracerProvider(resource=Resource.create({"service.name": "touchstone"}))
    provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
    trace.set_tracer_provider(provider)


@contextmanager
def span(name: str, **attributes: str | int | bool) -> Iterator[Span]:
    named = {f"touchstone.{key}": value for key, value in attributes.items()}
    with trace.get_tracer("touchstone").start_as_current_span(name, attributes=named) as current:
        yield current


def describe(current: Span, step: Step) -> None:
    """Put what a step did on its span, with a child for every tool call."""
    current.set_attribute("touchstone.result", step.result)
    if step.brief is None:
        return
    values = {
        "gen_ai.operation.name": "invoke_agent",
        "gen_ai.provider.name": "anthropic",
        "gen_ai.request.model": step.model,
        "gen_ai.usage.input_tokens": step.tokens_in,
        "gen_ai.usage.output_tokens": step.tokens_out,
        "touchstone.cost_usd": step.cost,
        "touchstone.brief": step.brief,
    }
    current.set_attributes({key: value for key, value in values.items() if value is not None})
    tracer = trace.get_tracer("touchstone")
    for call in step.calls:
        child = tracer.start_span(
            f"execute_tool {call.tool}",
            start_time=int(call.started * _NANO),
            attributes={
                "gen_ai.operation.name": "execute_tool",
                "gen_ai.tool.name": call.tool,
                "touchstone.target": call.target,
            },
        )
        if not call.ok:
            child.set_status(Status(StatusCode.ERROR, "refused"))
        child.end(end_time=int((call.started + call.seconds) * _NANO))
