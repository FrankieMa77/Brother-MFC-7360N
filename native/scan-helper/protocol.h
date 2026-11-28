#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace mfc {

enum ExitCode {
  ExitOk = 0,
  ExitUsage = 2,
  ExitDeviceNotFound = 10,
  ExitBusy = 11,
  ExitFeederEmpty = 12,
  ExitJam = 13,
  ExitCancelled = 14,
  ExitIO = 15
};

enum class Source { Flatbed, Adf };
enum class Mode { Color, Gray, Lineart };

struct ScanArguments {
  Source source = Source::Flatbed;
  Mode mode = Mode::Gray;
  int resolution = 0;
  bool hasArea = false;
  double x = 0;
  double y = 0;
  double width = 0;
  double height = 0;
};

struct Command {
  enum Kind { Probe, Scan, Selftest } kind = Probe;
  ScanArguments scan;
  bool slow = false;
};

bool parseArguments(int argc, char **argv, Command &command, std::string &error);

bool writeAll(int fd, const void *data, size_t length);
bool writePageHeader(int fd, uint32_t width, int bits, int channels, int dpi);
bool writeData(int fd, const uint8_t *data, size_t length);
bool writePageEnd(int fd, uint64_t lines);
bool writeFinish(int fd, int pages);

std::string jsonEscape(const std::string &text);
const char *sourceName(Source source);
const char *modeName(Mode mode);

}
