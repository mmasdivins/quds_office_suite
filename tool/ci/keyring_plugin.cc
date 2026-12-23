// Reads or writes a credential with the code of flutter_secure_storage_linux,
// to prove that the CLI and the desktop app use the same keyring item.
//
//   keyring_plugin read KEY
//   keyring_plugin write KEY VALUE
#include <cstring>
#include <iostream>

#include "Secret.hpp"

// The plugin has a static object and sets its label later. That order decides
// the schema name of the item, so it must be the same here.
static SecretStorage keyring;

int main(int argc, char **argv) {
  const std::string id = "com.crispstrobe.crispoffice";
  keyring.setLabel((id + "/FlutterSecureStorage").c_str());
  keyring.addAttribute("account", (id + ".secureStorage").c_str());
  try {
    if (argc == 4 && std::strcmp(argv[1], "write") == 0) {
      return keyring.addItem(argv[2], argv[3]) ? 0 : 1;
    }
    if (argc == 3 && std::strcmp(argv[1], "read") == 0) {
      std::cout << keyring.getItem(argv[2]);
      return 0;
    }
  } catch (const std::exception &error) {
    std::cerr << error.what() << std::endl;
    return 1;
  }
  return 64;
}
