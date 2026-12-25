enum NodeLatencyStatus { untested, testing, timeout, ok }

class NodeLatency {
  const NodeLatency._(this.status, {this.milliseconds});

  const NodeLatency.untested() : this._(NodeLatencyStatus.untested);
  const NodeLatency.testing() : this._(NodeLatencyStatus.testing);
  const NodeLatency.timeout() : this._(NodeLatencyStatus.timeout);
  const NodeLatency.ok(int milliseconds)
    : assert(milliseconds > 0),
      status = NodeLatencyStatus.ok,
      milliseconds = milliseconds;

  final NodeLatencyStatus status;
  final int? milliseconds;
}
