// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "flutter/fml/ascii_trie.h"

#include "flutter/fml/logging.h"

namespace fml {
typedef AsciiTrie::TrieNode TrieNode;
typedef AsciiTrie::TrieNodePtr TrieNodePtr;

namespace {
void Add(TrieNodePtr* trie, const char* entry) {
  if (!*trie) {
    *trie = std::make_unique<TrieNode>();
  }
  unsigned char ch = entry[0];
  if (ch == 0) {
    (*trie)->is_end = true;
    return;
  }
  FML_DCHECK(ch < AsciiTrie::kMaxAsciiValue);
  if (ch >= AsciiTrie::kMaxAsciiValue) {
    return;
  }
  Add(&(*trie)->children[ch], entry + 1);
}

TrieNodePtr MakeTrie(const std::vector<std::string>& entries) {
  TrieNodePtr result;
  for (const std::string& entry : entries) {
    if (!entry.empty()) {
      Add(&result, entry.c_str());
    }
  }
  return result;
}
}  // namespace

void AsciiTrie::Fill(const std::vector<std::string>& entries) {
  node_ = MakeTrie(entries);
}

bool AsciiTrie::Query(TrieNode* trie, const char* query) {
  FML_DCHECK(trie);
  TrieNode* node = trie;
  for (const char* p = query; !node->is_end; p++) {
    unsigned char ch = *p;
    if (ch == 0 || ch >= kMaxAsciiValue) {
      return false;
    }
    node = node->children[ch].get();
    if (!node) {
      return false;
    }
  }
  return true;
}
}  // namespace fml
