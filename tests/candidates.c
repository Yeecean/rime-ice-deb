/*
 * 真实 librime 候选查询小程序（面向 librime 1.16 的 rime_get_api() 接口）。
 *
 * 用法：candidates <user_data_dir> <shared_data_dir> <schema> <expected> <pinyin> [--learn]
 * 输出首页候选列表，并打印目标词条在该输入下的排名（未找到时 rank=0）。
 * 查询成功即返回 0；API 初始化或查询失败返回非零。首屏判定由调用方完成。
 */
#include <rime_api.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char** argv) {
  if (argc != 6 && !(argc == 7 && !strcmp(argv[6], "--learn"))) {
    fprintf(stderr,
            "usage: candidates <user_data_dir> <shared_data_dir> "
            "<schema> <expected> <pinyin> [--learn]\n");
    return 2;
  }

  const char* user_data_dir = argv[1];
  const char* shared_data_dir = argv[2];
  const char* schema = argv[3];
  const char* expected = argv[4];
  const char* pinyin = argv[5];

  RimeApi* rime = rime_get_api();
  if (rime == NULL) {
    fprintf(stderr, "rime_get_api() returned NULL\n");
    return 3;
  }

  RIME_STRUCT(RimeTraits, traits);
  traits.shared_data_dir = shared_data_dir;
  traits.user_data_dir = user_data_dir;
  traits.app_name = "rime.candidate_test";
  traits.min_log_level = 2;
  traits.log_dir = "";

  rime->setup(&traits);
  rime->initialize(&traits);

  RimeSessionId session = rime->create_session();
  if (session == 0) {
    fprintf(stderr, "create_session failed\n");
    rime->finalize();
    return 4;
  }

  if (!rime->select_schema(session, schema)) {
    fprintf(stderr, "select_schema failed: %s\n", schema);
    rime->destroy_session(session);
    rime->finalize();
    return 5;
  }

  if (!rime->simulate_key_sequence(session, pinyin)) {
    fprintf(stderr, "simulate_key_sequence failed: %s\n", pinyin);
    rime->destroy_session(session);
    rime->finalize();
    return 6;
  }

  RIME_STRUCT(RimeContext, context);
  if (!rime->get_context(session, &context)) {
    fprintf(stderr, "get_context failed\n");
    rime->destroy_session(session);
    rime->finalize();
    return 7;
  }

  int page_size = context.menu.page_size;
  int num_candidates = context.menu.num_candidates;
  int rank = 0;

  printf("schema=%s\n", schema);
  printf("pinyin=%s\n", pinyin);
  printf("page_size=%d\n", page_size);
  printf("num_candidates=%d\n", num_candidates);

  for (int i = 0; i < num_candidates; i++) {
    const char* text = context.menu.candidates[i].text;
    if (text == NULL) {
      text = "";
    }
    printf("candidate[%d]=%s\n", i + 1, text);
    if (rank == 0 && strcmp(text, expected) == 0) {
      rank = i + 1;
    }
  }

  rime->free_context(&context);
  int result = 0;
  if (argc == 7) {
    RIME_STRUCT(RimeCommit, commit);
    if (!rank || !rime->select_candidate(session, rank - 1) ||
        !rime->get_commit(session, &commit)) {
      result = 8;
    } else {
      if (!commit.text || strcmp(commit.text, expected)) result = 9;
      rime->free_commit(&commit);
    }
  }
  rime->destroy_session(session);
  rime->finalize();

  printf("rank=%d\n", rank);
  return result;
}
