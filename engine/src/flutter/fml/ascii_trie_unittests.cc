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
      {"positive: exact match", {"foo"}, "foo", true},
      {"positive: entry is prefix", {"foo"}, "foobar", true},
      {"positive: second entry matches", {"foo", "bar"}, "bar", true},
      {"positive: entry is prefix of another entry",
       {"foo", "foobar"},
       "fooba",
       true},
      {"negative: last character differs", {"foo"}, "fob", false},
      {"negative: second character differs", {"foo"}, "fz", false},
      {"negative: query shorter than entry", {"foo"}, "fo", false},
      {"negative: no entry matches", {"foo", "bar"}, "baz", false},
      {"boundary: one character entry, exact", {"a"}, "a", true},
      {"boundary: one character entry, prefix", {"a"}, "abc", true},
      {"boundary: one character entry, no match", {"a"}, "b", false},
      {"boundary: empty query", {"foo"}, "", false},
      {"boundary: no entries matches all", {}, "foo", true},
      {"boundary: query byte 0x7f", {"foo"}, "\x7f", false},
      {"corner: query byte 0x80", {"foo"}, "\x80", false},
      {"corner: non-ASCII query", {"foo"}, "\xC3\xA9", false},
      {"corner: non-ASCII after prefix", {"foo"}, "fo\xC3\xA9", false},
      // Entries are ASCII. An entry with a byte >= 128 never matches, in
      // debug and release builds.
      {"negative: non-ASCII entry, same query",
       {"\xC3\xA9"},
       "\xC3\xA9",
       false},
      {"negative: only non-ASCII entries match nothing",
       {"\xC3\xA9"},
       "foo",
       false},
      {"positive: ASCII entry next to a non-ASCII entry",
       {"\xC3\xA9", "foo"},
       "foo",
       true},
      {"corner: non-ASCII entry does not match its ASCII prefix",
       {"fo\xC3\xA9"},
       "foo",
       false},
  };
  for (const Case& c : cases) {
    AsciiTrie trie;
    trie.Fill(c.entries);
    EXPECT_EQ(trie.Query(c.query.c_str()), c.expected) << c.description;
  }
}
