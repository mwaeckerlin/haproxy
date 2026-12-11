/**

HAProxy init: shell-free entrypoint of the haproxy container.

Without arguments it replaces itself with
`haproxy -W -db -f /etc/haproxy/haproxy.cfg`; further arguments are appended,
so `-c` checks the configuration and ends.

With `--healthcheck` it asks the frontend `health` of the configuration,
`GET /healthz` on 127.0.0.1:8404, and exits 0 only on an HTTP status 200.
The image's HEALTHCHECK runs it, so the image needs no shell and no curl.

*/

#include <arpa/inet.h>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <iostream>
#include <netinet/in.h>
#include <string>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
#include <vector>

namespace {

constexpr const char *HAPROXY      = "/usr/sbin/haproxy";
constexpr const char *CONFIG       = "/etc/haproxy/haproxy.cfg";
constexpr int         HEALTH_PORT  = 8404;
constexpr const char *HEALTH_PATH  = "/healthz";

int
health_probe() {
  const int s = socket(AF_INET, SOCK_STREAM, 0);
  if (s < 0) {
    std::perror("health check: socket");
    return 1;
  }
  timeval timeout{3, 0};
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
  setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout);
  sockaddr_in addr{};
  addr.sin_family = AF_INET;
  addr.sin_port = htons(HEALTH_PORT);
  inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr);
  if (connect(s, reinterpret_cast<sockaddr *>(&addr), sizeof addr) != 0) {
    std::cerr << "health check: nothing answers on 127.0.0.1:" << HEALTH_PORT
              << " (" << std::strerror(errno) << "); the configuration needs the frontend health" << std::endl;
    close(s);
    return 1;
  }
  const std::string request = std::string("GET ") + HEALTH_PATH + " HTTP/1.0\r\nHost: localhost\r\n\r\n";
  if (send(s, request.data(), request.size(), MSG_NOSIGNAL) != static_cast<ssize_t>(request.size())) {
    std::cerr << "health check: the request could not be sent" << std::endl;
    close(s);
    return 1;
  }
  std::string answer;
  char buffer[256];
  while (answer.find("\r\n") == std::string::npos) {
    const ssize_t n = recv(s, buffer, sizeof buffer, 0);
    if (n <= 0) break;
    answer.append(buffer, static_cast<std::size_t>(n));
  }
  close(s);
  const std::string status = answer.substr(0, answer.find("\r\n"));
  // "HTTP/1.0 200 OK" or "HTTP/1.1 200 OK"
  if (status.rfind("HTTP/1.", 0) == 0 && status.size() >= 13 && status.compare(8, 5, " 200 ") == 0)
    return 0;
  std::cerr << "health check: " << HEALTH_PATH << " on port " << HEALTH_PORT << " answered «" << status
            << "», expected status 200" << std::endl;
  return 1;
}

} // namespace

int main(int argc, char *argv[]) {
  if (argc > 1 && std::string(argv[1]) == "--healthcheck") return health_probe();

  std::vector<const char *> args{"haproxy", "-W", "-db", "-f", CONFIG};
  for (int i = 1; i < argc; ++i) args.push_back(argv[i]);
  args.push_back(nullptr);
  execv(HAPROXY, const_cast<char *const *>(args.data()));
  std::perror(HAPROXY);
  return 1;
}
