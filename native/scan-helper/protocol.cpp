#include "protocol.h"

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <unistd.h>

namespace mfc {

namespace {

bool parseInteger(const char *text, int minimum, int maximum, int &value) {
  if (text == nullptr || *text == '\0') {
    return false;
  }
  char *end = nullptr;
  errno = 0;
  long parsed = strtol(text, &end, 10);
  if (errno != 0 || *end != '\0' || parsed < minimum || parsed > maximum) {
    return false;
  }
  value = static_cast<int>(parsed);
  return true;
}

bool parseDouble(const char *text, double &value) {
  if (text == nullptr || *text == '\0') {
    return false;
  }
  char *end = nullptr;
  errno = 0;
  double parsed = strtod(text, &end);
  if (errno != 0 || *end != '\0' || !(parsed >= 0) || parsed > 100000) {
    return false;
  }
  value = parsed;
  return true;
}

bool parseArea(const char *text, ScanArguments &scan) {
  std::string rest(text);
  double parts[4];
  for (int index = 0; index < 4; ++index) {
    size_t comma = rest.find(',');
    bool last = index == 3;
    if (last != (comma == std::string::npos)) {
      return false;
    }
    std::string piece = last ? rest : rest.substr(0, comma);
    if (!parseDouble(piece.c_str(), parts[index])) {
      return false;
    }
    if (!last) {
      rest = rest.substr(comma + 1);
    }
  }
  if (parts[2] <= 0 || parts[3] <= 0) {
    return false;
  }
  scan.hasArea = true;
  scan.x = parts[0];
  scan.y = parts[1];
  scan.width = parts[2];
  scan.height = parts[3];
  return true;
}

}

bool parseArguments(int argc, char **argv, Command &command, std::string &error) {
  if (argc < 2) {
    error = "missing subcommand";
    return false;
  }
  std::string name = argv[1];
  if (name == "probe") {
    if (argc != 2) {
      error = "probe takes no arguments";
      return false;
    }
    command.kind = Command::Probe;
    return true;
  }
  if (name == "selftest") {
    command.kind = Command::Selftest;
    for (int index = 2; index < argc; ++index) {
      if (strcmp(argv[index], "--slow") == 0) {
        command.slow = true;
      } else {
        error = std::string("unknown argument ") + argv[index];
        return false;
      }
    }
    return true;
  }
  if (name != "scan") {
    error = "unknown subcommand " + name;
    return false;
  }
  command.kind = Command::Scan;
  bool haveSource = false;
  bool haveMode = false;
  bool haveResolution = false;
  for (int index = 2; index < argc; index += 2) {
    std::string option = argv[index];
    if (index + 1 >= argc) {
      error = "missing value for " + option;
      return false;
    }
    const char *value = argv[index + 1];
    if (option == "--source" && !haveSource) {
      if (strcmp(value, "flatbed") == 0) {
        command.scan.source = Source::Flatbed;
      } else if (strcmp(value, "adf") == 0) {
        command.scan.source = Source::Adf;
      } else {
        error = "invalid source";
        return false;
      }
      haveSource = true;
    } else if (option == "--mode" && !haveMode) {
      if (strcmp(value, "color") == 0) {
        command.scan.mode = Mode::Color;
      } else if (strcmp(value, "gray") == 0) {
        command.scan.mode = Mode::Gray;
      } else if (strcmp(value, "lineart") == 0) {
        command.scan.mode = Mode::Lineart;
      } else {
        error = "invalid mode";
        return false;
      }
      haveMode = true;
    } else if (option == "--resolution" && !haveResolution) {
      if (!parseInteger(value, 50, 2400, command.scan.resolution)) {
        error = "invalid resolution";
        return false;
      }
      haveResolution = true;
    } else if (option == "--area" && !command.scan.hasArea) {
      if (!parseArea(value, command.scan)) {
        error = "invalid area";
        return false;
      }
    } else {
      error = "unknown or repeated argument " + option;
      return false;
    }
  }
  if (!haveSource || !haveMode || !haveResolution) {
    error = "scan requires --source, --mode and --resolution";
    return false;
  }
  return true;
}

bool writeAll(int fd, const void *data, size_t length) {
  const uint8_t *cursor = static_cast<const uint8_t *>(data);
  while (length > 0) {
    ssize_t written = write(fd, cursor, length);
    if (written < 0) {
      if (errno == EINTR) {
        continue;
      }
      return false;
    }
    cursor += written;
    length -= static_cast<size_t>(written);
  }
  return true;
}

bool writePageHeader(int fd, uint32_t width, int bits, int channels, int dpi) {
  char line[96];
  int count = snprintf(line, sizeof line, "P %u %d %d %d\n", width, bits, channels, dpi);
  return writeAll(fd, line, static_cast<size_t>(count));
}

bool writeData(int fd, const uint8_t *data, size_t length) {
  char line[48];
  int count = snprintf(line, sizeof line, "D %zu\n", length);
  return writeAll(fd, line, static_cast<size_t>(count)) && writeAll(fd, data, length);
}

bool writePageEnd(int fd, uint64_t lines) {
  char line[48];
  int count = snprintf(line, sizeof line, "E %llu\n", static_cast<unsigned long long>(lines));
  return writeAll(fd, line, static_cast<size_t>(count));
}

bool writeFinish(int fd, int pages) {
  char line[48];
  int count = snprintf(line, sizeof line, "F %d\n", pages);
  return writeAll(fd, line, static_cast<size_t>(count));
}

std::string jsonEscape(const std::string &text) {
  std::string out;
  for (unsigned char character : text) {
    switch (character) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (character < 0x20) {
          char buffer[8];
          snprintf(buffer, sizeof buffer, "\\u%04x", character);
          out += buffer;
        } else {
          out += static_cast<char>(character);
        }
    }
  }
  return out;
}

const char *sourceName(Source source) {
  return source == Source::Flatbed ? "flatbed" : "adf";
}

const char *modeName(Mode mode) {
  switch (mode) {
    case Mode::Color: return "color";
    case Mode::Gray: return "gray";
    default: return "lineart";
  }
}

}
