import { decrementStatus } from "@/components/KageNinden/utils";
import type { StatusEffect } from "@/components/KageNinden/types";

test("ターンが0になったステータスは削除される", () => {
  const effects: StatusEffect[] = [
    { id: "poison", name: "毒", turns: 1 },
    { id: "stun", name: "スタン", turns: 2 },
  ];
  const result = decrementStatus(effects);
  expect(result.length).toBe(1);
  expect(result[0].id).toBe("stun");
  expect(result[0].turns).toBe(1);
});

test("全ステータスが期限切れなら空配列を返す", () => {
  const effects: StatusEffect[] = [
    { id: "poison", name: "毒", turns: 1 },
  ];
  const result = decrementStatus(effects);
  expect(result.length).toBe(0);
});

test("空配列は空配列を返す", () => {
  expect(decrementStatus([])).toEqual([]);
});
