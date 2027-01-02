import pytest
from opentelemetry import trace as otel
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

from touchstone import runner


@pytest.fixture
def spans(monkeypatch):
    exporter = InMemorySpanExporter()
    provider = TracerProvider()
    provider.add_span_processor(SimpleSpanProcessor(exporter))
    monkeypatch.setattr(otel, "get_tracer", provider.get_tracer)
    return exporter


def test_a_run_is_one_trace_without_any_content(tools, spans):
    runner.start(tools, "audit")
    found = {span.name: span for span in spans.get_finished_spans()}
    run, repair, tool = found["run"], found["repair"], found["execute_tool report_fix"]
    assert repair.parent.span_id == run.context.span_id
    assert tool.parent.span_id == repair.context.span_id
    assert repair.attributes["gen_ai.usage.input_tokens"] == 10
    assert repair.attributes["gen_ai.request.model"] == "stand-in"
    everything = " ".join(str(span.attributes) for span in found.values())
    assert "last()" not in everything and "IndexError" not in everything
