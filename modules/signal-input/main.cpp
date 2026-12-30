#include "qualia.hpp"

#include <algorithm>

// Stub signal source: no inputs, one output port. The user sets a normalized
// strength on the UI slider and presses Send; the value goes to the workspace
// graph for downstream modules such as MyoLift.
class SignalInput final : public qualia::Module {
 public:
  void initialize(const qualia::Json& message) override {
    parameters(message.at("parameters"));
  }
  void parameters(const qualia::Json& values) override {
    strength_ = std::clamp(values.value("strength", 0.0), 0.0, 1.0);
    state({{"status", "Готов к отправке"}});
  }
  void event(const std::string& id, const qualia::Json&) override {
    if (id != "send") return;
    state({{"status", "Сигнал отправлен: " + std::to_string(strength_).substr(0, 4)}});
    emit("signal", strength_);
  }
 private:
  double strength_ = 0.0;
};
int main() { SignalInput module; return module.run(); }
