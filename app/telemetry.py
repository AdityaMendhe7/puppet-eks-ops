"""OpenTelemetry setup for the Release API."""
import os

from opentelemetry import metrics, trace
from opentelemetry.trace import SpanKind, Status, StatusCode


def configure():
    if not os.environ.get("OTEL_EXPORTER_OTLP_ENDPOINT"):
        return
    from opentelemetry.exporter.otlp.proto.http.metric_exporter import OTLPMetricExporter
    from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
    from opentelemetry.sdk.metrics import MeterProvider
    from opentelemetry.sdk.metrics.export import PeriodicExportingMetricReader
    from opentelemetry.sdk.metrics.view import ExplicitBucketHistogramAggregation, View
    from opentelemetry.sdk.resources import Resource
    from opentelemetry.sdk.trace import TracerProvider
    from opentelemetry.sdk.trace.export import BatchSpanProcessor

    resource = Resource.create({"service.name": "release-api"})
    traces = TracerProvider(resource=resource)
    traces.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
    trace.set_tracer_provider(traces)
    reader = PeriodicExportingMetricReader(OTLPMetricExporter(), export_interval_millis=10000)
    latency = View(instrument_name="release_http_duration_seconds",
                   aggregation=ExplicitBucketHistogramAggregation(
                       boundaries=[0.001, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10]))
    metrics.set_meter_provider(MeterProvider(resource=resource, metric_readers=[reader], views=[latency]))


configure()
tracer = trace.get_tracer("release-api")
meter = metrics.get_meter("release-api")
requests = meter.create_counter("release_http_requests")
duration = meter.create_histogram("release_http_duration_seconds", unit="s")


def request_span(route):
    return tracer.start_as_current_span("GET " + route, kind=SpanKind.SERVER,
                                        attributes={"http.request.method": "GET", "http.route": route})


def record(span, route, status, seconds):
    attributes = {"http_route": route, "http_status_code": str(status)}
    span.set_attribute("http.response.status_code", status)
    if status >= 500:
        span.set_status(Status(StatusCode.ERROR))
    requests.add(1, attributes)
    duration.record(seconds, attributes)
