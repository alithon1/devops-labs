package com.example

import kotlin.test.Test
import kotlin.test.assertEquals

class SmokeTest {
    @Test
    fun `intentionally failing test to prove CI gate`() {
        // Намеренно неверное утверждение — тест упадёт
        assertEquals(1, 2, "CI gate must block deploy on failing tests")
    }
}
