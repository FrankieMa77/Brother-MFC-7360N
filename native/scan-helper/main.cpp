#include <algorithm>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string>
#include <vector>
#include <strings.h>
#include <unistd.h>

extern "C" {
#include <sane/sane.h>
#include <sane/saneopts.h>
#include <sane/sanei_usb.h>
}

#include "protocol.h"

namespace {

volatile sig_atomic_t cancelRequested = 0;

void onSignal(int) {
  cancelRequested = 1;
}

void installSignals() {
  struct sigaction action;
  memset(&action, 0, sizeof action);
  action.sa_handler = onSignal;
  sigemptyset(&action.sa_mask);
  sigaction(SIGTERM, &action, nullptr);
  sigaction(SIGINT, &action, nullptr);
  signal(SIGPIPE, SIG_IGN);
}

void diagnostic(const char *format, const char *detail) {
  fprintf(stderr, "mfc7360n-scan: ");
  fprintf(stderr, format, detail);
  fprintf(stderr, "\n");
}

bool sleepMilliseconds(long milliseconds) {
  struct timespec remaining;
  remaining.tv_sec = milliseconds / 1000;
  remaining.tv_nsec = (milliseconds % 1000) * 1000000L;
  while (nanosleep(&remaining, &remaining) != 0) {
    if (cancelRequested) {
      return false;
    }
  }
  return !cancelRequested;
}

int selftest(bool slow) {
  struct Page {
    uint32_t width;
    uint32_t lines;
    int channels;
    int dpi;
  };
  const Page pages[] = {{64, 48, 1, 100}, {48, 32, 3, 150}};
  const size_t chunk = 777;
  int number = 0;
  for (const Page &page : pages) {
    if (!mfc::writePageHeader(1, page.width, 8, page.channels, page.dpi)) {
      return mfc::ExitIO;
    }
    size_t rowBytes = static_cast<size_t>(page.width) * static_cast<size_t>(page.channels);
    std::vector<uint8_t> pixels(rowBytes * page.lines);
    for (uint32_t y = 0; y < page.lines; ++y) {
      for (size_t x = 0; x < rowBytes; ++x) {
        pixels[y * rowBytes + x] = static_cast<uint8_t>(x * 3 + y * 5 + static_cast<size_t>(number) * 7);
      }
    }
    for (size_t offset = 0; offset < pixels.size(); offset += chunk) {
      if (cancelRequested) {
        return mfc::ExitCancelled;
      }
      size_t length = pixels.size() - offset < chunk ? pixels.size() - offset : chunk;
      if (!mfc::writeData(1, pixels.data() + offset, length)) {
        return mfc::ExitIO;
      }
      if (slow && !sleepMilliseconds(250)) {
        return mfc::ExitCancelled;
      }
    }
    if (!mfc::writePageEnd(1, page.lines)) {
      return mfc::ExitIO;
    }
    ++number;
  }
  return mfc::writeFinish(1, number) ? mfc::ExitOk : mfc::ExitIO;
}

int exitCodeFor(SANE_Status status) {
  switch (status) {
    case SANE_STATUS_GOOD:
    case SANE_STATUS_EOF:
      return mfc::ExitOk;
    case SANE_STATUS_DEVICE_BUSY:
    case SANE_STATUS_ACCESS_DENIED:
      return mfc::ExitBusy;
    case SANE_STATUS_NO_DOCS:
      return mfc::ExitFeederEmpty;
    case SANE_STATUS_JAMMED:
    case SANE_STATUS_COVER_OPEN:
      return mfc::ExitJam;
    case SANE_STATUS_CANCELLED:
      return mfc::ExitCancelled;
    case SANE_STATUS_INVAL:
      return mfc::ExitUsage;
    default:
      return mfc::ExitIO;
  }
}

bool equalsIgnoreCase(const char *left, const char *right) {
  return strcasecmp(left, right) == 0;
}

class Session {
 public:
  int open() {
    configureTrace();
    SANE_Int version = 0;
    SANE_Status status = sane_init(&version, nullptr);
    if (status != SANE_STATUS_GOOD) {
      diagnostic("sane_init failed: %s", sane_strstatus(status));
      return mfc::ExitIO;
    }
    initialized_ = true;
    const SANE_Device **devices = nullptr;
    status = sane_get_devices(&devices, SANE_TRUE);
    if (status != SANE_STATUS_GOOD) {
      diagnostic("sane_get_devices failed: %s", sane_strstatus(status));
      return exitCodeFor(status);
    }
    if (devices == nullptr || devices[0] == nullptr) {
      diagnostic("%s", "no scanner found");
      return mfc::ExitDeviceNotFound;
    }
    name_ = devices[0]->name;
    vendor_ = devices[0]->vendor ? devices[0]->vendor : "";
    model_ = devices[0]->model ? devices[0]->model : "";
    status = sane_open(name_.c_str(), &handle_);
    if (status != SANE_STATUS_GOOD) {
      diagnostic("sane_open failed: %s", sane_strstatus(status));
      return exitCodeFor(status);
    }
    opened_ = true;
    return mfc::ExitOk;
  }

  void close() {
    if (opened_) {
      sane_cancel(handle_);
      sane_close(handle_);
      opened_ = false;
    }
    if (initialized_) {
      sane_exit();
      initialized_ = false;
    }
  }

  ~Session() { close(); }

  const std::string &deviceName() const { return name_; }
  const std::string &vendor() const { return vendor_; }
  const std::string &model() const { return model_; }

  int findOption(const char *name) const {
    SANE_Int count = 0;
    SANE_Int info = 0;
    if (sane_control_option(handle_, 0, SANE_ACTION_GET_VALUE, &count, &info) != SANE_STATUS_GOOD) {
      return -1;
    }
    for (SANE_Int index = 1; index < count; ++index) {
      const SANE_Option_Descriptor *descriptor = sane_get_option_descriptor(handle_, index);
      if (descriptor != nullptr && descriptor->name != nullptr && strcmp(descriptor->name, name) == 0) {
        return index;
      }
    }
    return -1;
  }

  const SANE_Option_Descriptor *descriptor(int index) const {
    return sane_get_option_descriptor(handle_, index);
  }

  std::vector<std::string> stringChoices(const char *optionName) const {
    std::vector<std::string> choices;
    int index = findOption(optionName);
    if (index < 0) {
      return choices;
    }
    const SANE_Option_Descriptor *option = descriptor(index);
    if (option->constraint_type == SANE_CONSTRAINT_STRING_LIST && option->constraint.string_list) {
      for (const SANE_String_Const *item = option->constraint.string_list; *item; ++item) {
        choices.push_back(*item);
      }
    }
    return choices;
  }

  SANE_Status setString(const char *optionName, const std::string &value) {
    int index = findOption(optionName);
    if (index < 0) {
      return SANE_STATUS_UNSUPPORTED;
    }
    std::vector<char> buffer(value.begin(), value.end());
    buffer.resize(std::max<size_t>(value.size() + 1, static_cast<size_t>(descriptor(index)->size)), '\0');
    SANE_Int info = 0;
    return sane_control_option(handle_, index, SANE_ACTION_SET_VALUE, buffer.data(), &info);
  }

  SANE_Status setNumber(const char *optionName, double value, bool millimeters) {
    int index = findOption(optionName);
    if (index < 0) {
      return SANE_STATUS_UNSUPPORTED;
    }
    SANE_Word word = descriptor(index)->type == SANE_TYPE_FIXED || millimeters
                         ? SANE_FIX(value)
                         : static_cast<SANE_Word>(value);
    SANE_Int info = 0;
    return sane_control_option(handle_, index, SANE_ACTION_SET_VALUE, &word, &info);
  }

  SANE_Handle handle() const { return handle_; }

 private:
  void configureTrace() {
#ifdef MFC_USB_TRACE
    const char *replay = getenv("MFC_USB_REPLAY");
    const char *record = getenv("MFC_USB_RECORD");
    if (replay != nullptr && *replay != '\0') {
      if (sanei_usb_testing_enable_replay(replay, 0) != SANE_STATUS_GOOD) {
        diagnostic("cannot load replay trace %s", replay);
      }
    } else if (record != nullptr && *record != '\0') {
      sanei_usb_testing_enable_record(record, "brother_mfp");
    }
#endif
  }

  std::string name_;
  std::string vendor_;
  std::string model_;
  SANE_Handle handle_ = nullptr;
  bool initialized_ = false;
  bool opened_ = false;
};

std::string pickChoice(const std::vector<std::string> &choices, const char *wanted, bool prefix) {
  for (const std::string &choice : choices) {
    if (equalsIgnoreCase(choice.c_str(), wanted)) {
      return choice;
    }
  }
  if (prefix) {
    size_t length = strlen(wanted);
    for (const std::string &choice : choices) {
      if (strncasecmp(choice.c_str(), wanted, length) == 0) {
        return choice;
      }
    }
  }
  return std::string();
}

std::string sourceChoice(const std::vector<std::string> &choices, mfc::Source source) {
  if (source == mfc::Source::Flatbed) {
    return pickChoice(choices, "Flatbed", false);
  }
  std::string exact = pickChoice(choices, "Automatic Document Feeder", false);
  return exact.empty() ? pickChoice(choices, "Automatic Document Feeder", true) : exact;
}

std::string modeChoice(const std::vector<std::string> &choices, mfc::Mode mode) {
  switch (mode) {
    case mfc::Mode::Color: return pickChoice(choices, "Color", false);
    case mfc::Mode::Gray: return pickChoice(choices, "Gray", false);
    default: return pickChoice(choices, "Lineart", false);
  }
}

void appendQuoted(std::string &out, const std::vector<std::string> &items) {
  out += "[";
  for (size_t index = 0; index < items.size(); ++index) {
    if (index > 0) {
      out += ",";
    }
    out += "\"" + mfc::jsonEscape(items[index]) + "\"";
  }
  out += "]";
}

int probe() {
  Session session;
  int code = session.open();
  if (code != mfc::ExitOk) {
    return code;
  }
  std::vector<std::string> sources;
  for (const std::string &choice : session.stringChoices(SANE_NAME_SCAN_SOURCE)) {
    if (equalsIgnoreCase(choice.c_str(), "Flatbed")) {
      sources.push_back("flatbed");
    } else if (strncasecmp(choice.c_str(), "Automatic Document Feeder", 25) == 0 &&
               std::find(sources.begin(), sources.end(), "adf") == sources.end()) {
      sources.push_back("adf");
    }
  }
  std::vector<std::string> modes;
  std::vector<std::string> modeChoices = session.stringChoices(SANE_NAME_SCAN_MODE);
  const mfc::Mode allModes[] = {mfc::Mode::Color, mfc::Mode::Gray, mfc::Mode::Lineart};
  for (mfc::Mode mode : allModes) {
    if (!modeChoice(modeChoices, mode).empty()) {
      modes.push_back(mfc::modeName(mode));
    }
  }
  std::string resolutions = "[";
  int resolutionIndex = session.findOption(SANE_NAME_SCAN_RESOLUTION);
  if (resolutionIndex >= 0) {
    const SANE_Option_Descriptor *option = session.descriptor(resolutionIndex);
    bool fixed = option->type == SANE_TYPE_FIXED;
    if (option->constraint_type == SANE_CONSTRAINT_WORD_LIST) {
      for (SANE_Word item = 1; item <= option->constraint.word_list[0]; ++item) {
        if (item > 1) {
          resolutions += ",";
        }
        SANE_Word value = option->constraint.word_list[item];
        resolutions += std::to_string(fixed ? static_cast<int>(SANE_UNFIX(value)) : value);
      }
    } else if (option->constraint_type == SANE_CONSTRAINT_RANGE) {
      SANE_Word step = option->constraint.range->quant > 0 ? option->constraint.range->quant : 1;
      bool first = true;
      for (SANE_Word value = option->constraint.range->min; value <= option->constraint.range->max;
           value += step) {
        resolutions += (first ? "" : ",") + std::to_string(fixed ? static_cast<int>(SANE_UNFIX(value)) : value);
        first = false;
      }
    }
  }
  resolutions += "]";
  double width = 0;
  double height = 0;
  int brX = session.findOption(SANE_NAME_SCAN_BR_X);
  int brY = session.findOption(SANE_NAME_SCAN_BR_Y);
  if (brX >= 0 && session.descriptor(brX)->constraint_type == SANE_CONSTRAINT_RANGE) {
    width = SANE_UNFIX(session.descriptor(brX)->constraint.range->max);
  }
  if (brY >= 0 && session.descriptor(brY)->constraint_type == SANE_CONSTRAINT_RANGE) {
    height = SANE_UNFIX(session.descriptor(brY)->constraint.range->max);
  }
  std::string json = "{\"device\":\"" + mfc::jsonEscape(session.vendor() + " " + session.model()) +
                     "\",\"name\":\"" + mfc::jsonEscape(session.deviceName()) + "\",\"sources\":";
  appendQuoted(json, sources);
  json += ",\"modes\":";
  appendQuoted(json, modes);
  char area[96];
  snprintf(area, sizeof area, "{\"width\":%.1f,\"height\":%.1f}", width, height);
  json += ",\"resolutions\":" + resolutions + ",\"maxAreaMm\":" + area + "}\n";
  return mfc::writeAll(1, json.data(), json.size()) ? mfc::ExitOk : mfc::ExitIO;
}

int readPage(Session &session, const mfc::ScanArguments &scan, int &pages) {
  SANE_Parameters parameters;
  SANE_Status status = sane_get_parameters(session.handle(), &parameters);
  if (status != SANE_STATUS_GOOD) {
    return exitCodeFor(status);
  }
  int channels = parameters.format == SANE_FRAME_RGB ? 3 : 1;
  if ((parameters.format != SANE_FRAME_RGB && parameters.format != SANE_FRAME_GRAY) ||
      (parameters.depth != 8 && parameters.depth != 1) || parameters.bytes_per_line <= 0) {
    diagnostic("%s", "unsupported frame format");
    return mfc::ExitIO;
  }
  if (!mfc::writePageHeader(1, static_cast<uint32_t>(parameters.pixels_per_line), parameters.depth, channels,
                            scan.resolution)) {
    return mfc::ExitIO;
  }
  std::vector<SANE_Byte> buffer(65536);
  uint64_t total = 0;
  for (;;) {
    if (cancelRequested) {
      return mfc::ExitCancelled;
    }
    SANE_Int length = 0;
    status = sane_read(session.handle(), buffer.data(), static_cast<SANE_Int>(buffer.size()), &length);
    if (length > 0) {
      if (!mfc::writeData(1, buffer.data(), static_cast<size_t>(length))) {
        return mfc::ExitIO;
      }
      total += static_cast<uint64_t>(length);
    }
    if (status == SANE_STATUS_EOF) {
      break;
    }
    if (status != SANE_STATUS_GOOD) {
      diagnostic("sane_read failed: %s", sane_strstatus(status));
      return exitCodeFor(status);
    }
  }
  if (!mfc::writePageEnd(1, total / static_cast<uint64_t>(parameters.bytes_per_line))) {
    return mfc::ExitIO;
  }
  ++pages;
  return mfc::ExitOk;
}

int scanPages(const mfc::ScanArguments &scan) {
  Session session;
  int code = session.open();
  if (code != mfc::ExitOk) {
    return code;
  }
  std::string source = sourceChoice(session.stringChoices(SANE_NAME_SCAN_SOURCE), scan.source);
  std::string mode = modeChoice(session.stringChoices(SANE_NAME_SCAN_MODE), scan.mode);
  if (source.empty() || mode.empty()) {
    diagnostic("%s", "source or mode not supported by the scanner");
    return mfc::ExitUsage;
  }
  SANE_Status status = session.setString(SANE_NAME_SCAN_SOURCE, source);
  if (status == SANE_STATUS_GOOD) {
    status = session.setString(SANE_NAME_SCAN_MODE, mode);
  }
  if (status == SANE_STATUS_GOOD) {
    status = session.setNumber(SANE_NAME_SCAN_RESOLUTION, scan.resolution, false);
  }
  if (status == SANE_STATUS_GOOD && scan.hasArea) {
    status = session.setNumber(SANE_NAME_SCAN_TL_X, scan.x, true);
    if (status == SANE_STATUS_GOOD) status = session.setNumber(SANE_NAME_SCAN_TL_Y, scan.y, true);
    if (status == SANE_STATUS_GOOD) status = session.setNumber(SANE_NAME_SCAN_BR_X, scan.x + scan.width, true);
    if (status == SANE_STATUS_GOOD) status = session.setNumber(SANE_NAME_SCAN_BR_Y, scan.y + scan.height, true);
  }
  if (status != SANE_STATUS_GOOD) {
    diagnostic("cannot apply scan options: %s", sane_strstatus(status));
    return status == SANE_STATUS_UNSUPPORTED ? mfc::ExitUsage : exitCodeFor(status);
  }
  int pages = 0;
  for (;;) {
    if (cancelRequested) {
      return mfc::ExitCancelled;
    }
    status = sane_start(session.handle());
    if (status == SANE_STATUS_NO_DOCS && pages > 0) {
      break;
    }
    if (status != SANE_STATUS_GOOD) {
      diagnostic("sane_start failed: %s", sane_strstatus(status));
      return exitCodeFor(status);
    }
    code = readPage(session, scan, pages);
    if (code != mfc::ExitOk) {
      return code;
    }
    if (scan.source == mfc::Source::Flatbed) {
      break;
    }
  }
  return mfc::writeFinish(1, pages) ? mfc::ExitOk : mfc::ExitIO;
}

}

int main(int argc, char **argv) {
  mfc::Command command;
  std::string error;
  if (!mfc::parseArguments(argc, argv, command, error)) {
    fprintf(stderr, "mfc7360n-scan: %s\n", error.c_str());
    fprintf(stderr, "usage: mfc7360n-scan probe | selftest [--slow] | scan --source flatbed|adf "
                    "--mode color|gray|lineart --resolution N [--area x,y,w,h]\n");
    return mfc::ExitUsage;
  }
  installSignals();
  switch (command.kind) {
    case mfc::Command::Probe: return probe();
    case mfc::Command::Selftest: return selftest(command.slow);
    default: return scanPages(command.scan);
  }
}
