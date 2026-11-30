// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "flutter/fml/ascii_trie.h"

#include "gtest/gtest.h"

using fml::AsciiTrie;

TEST(AsciiTableTest, Simple) {
  AsciiTrie trie;
  auto entries = std::vector<std::string>{"foo"};
  trie.Fill(entries);
  ASSERT_TRUE(trie.Query("foobar"));
  ASSERT_FALSE(trie.Query("google"));
}

TEST(AsciiTableTest, ExactMatch) {
  AsciiTrie trie;
  auto entries = std::vector<std::string>{"foo"};
  trie.Fill(entries);
  ASSERT_TRUE(trie.Query("foo"));
}

TEST(AsciiTableTest, Empty) {
  AsciiTrie trie;
  ASSERT_TRUE(trie.Query("foo"));
}

TEST(AsciiTableTest, MultipleEntries) {
  AsciiTrie trie;
  auto entries = std::vector<std::string>{"foo", "bar"};
  trie.Fill(entries);
  ASSERT_TRUE(trie.Query("foozzz"));
  ASSERT_TRUE(trie.Query("barzzz"));
}

TEST(AsciiTableTest, QueryMatchesWholeEntry) {
  struct Case {
    std::string description;
    std::vector<std::string> entries;
    std::string query;
    bool expected;
  };
  const Case cases[] = {
      {"exact match", {"foo"}, "foo", true},
      {"entry is prefix", {"foo"}, "foobar", true},
      {"last character differs", {"foo"}, "fob", false},
      {"query shorter than entry", {"foo"}, "fo", false},
      {"single character entry, exact", {"a"}, "a", true},
      {"single character entry, prefix", {"a"}, "abc", true},
      {"single character entry, no match", {"a"}, "b", false},
      {"entry is prefix of another entry", {"foo", "foobar"}, "foox", true},
      {"second entry matches", {"foo", "bar"}, "bar", true},
      {"empty query", {"foo"}, "", false},
      {"non-ASCII query", {"foo"}, "\xC3\xA9", false},
      {"non-ASCII after prefix", {"foo"}, "fo\xC3\xA9", false},
  };
  for (const Case& c : cases) {
    AsciiTrie trie;
    trie.Fill(c.entries);
    EXPECT_EQ(trie.Query(c.query.c_str()), c.expected) << c.description;
  }
}
