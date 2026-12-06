import Testing

@testable import VisionBackend

/// `SQLiteRealText.render` against the text Bun's bundled SQLite 3.53.4 (the parity recorder's)
/// stored for each double bound into a TEXT column (`CAST(? AS REAL)` for safe integers, which
/// Bun binds as INTEGER). The vectors cover the generator's edge numbers (2^53, 5e-324,
/// DBL_MAX, 0.1 + 0.2), subnormals, and seeded random bit patterns and magnitudes.
@Suite struct SQLiteRealTextTests {
    static let recorded: [(UInt64, String)] = [
        (0x0000_0000_0000_0000, "0.0"),
        (0x8000_0000_0000_0000, "0.0"),
        (0x401c_0000_0000_0000, "7.0"),
        (0xbff0_0000_0000_0000, "-1.0"),
        (0x4059_0000_0000_0000, "100.0"),
        (0x3fb9_9999_9999_999a, "0.1"),
        (0x3fe0_0000_0000_0000, "0.5"),
        (0x4058_ff5c_28f5_c28f, "99.99"),
        (0x4059_0001_a36e_2eb2, "100.0001"),
        (0x3fd3_3333_3333_3334, "0.30000000000000004"),
        (0x3fd5_5555_5555_5555, "0.33333333333333332"),
        (0x3fe5_5555_5555_5555, "0.66666666666666663"),
        (0x4048_bc28_f5c2_8f5c, "49.47"),
        (0x4340_0000_0000_0000, "9007199254740992.0"),
        (0x4340_0000_0000_0001, "9007199254740994.0"),
        (0xc340_0000_0000_0000, "-9007199254740992.0"),
        (0x0000_0000_0000_0001, "4.9406564584124654e-324"),
        (0x0000_1268_8b70_e62b, "9.9999999999999695e-311"),
        (0x0010_0000_0000_0000, "2.2250738585072014e-308"),
        (0x7fef_ffff_ffff_ffff, "1.7976931348623157e+308"),
        (0x7fe1_ccf3_85eb_c8a0, "1.0e+308"),
        (0x01a5_6e1f_c2f8_f359, "1.0e-300"),
        (0x430c_6bf5_2634_0000, "1000000000000000.0"),
        (0xc30c_6bf5_2634_0000, "-1000000000000000.0"),
        (0x4341_c379_37e0_8000, "10000000000000000.0"),
        (0x444b_1ae4_d6e2_ef50, "1.0e+21"),
        (0x3e7a_d7f2_9abc_af48, "1.0e-07"),
        (0x3ee4_f8b5_88e3_68f1, "1.0e-05"),
        (0x3f1a_36e2_eb1c_432d, "0.0001"),
        (0x43b0_0000_0000_0000, "1.152921504606847e+18"),
        (0x419d_6f34_547e_6b75, "123456789.12345679"),
        (0x4009_21fb_5444_2d18, "3.1415926535897931"),
        (0x4000_cccc_cccc_ccce, "2.1000000000000005"),
        (0x4000_cccc_cccc_ccce, "2.1000000000000005"),
        (0x44b5_2d02_c7e1_4af6, "1.0e+23"),
        (0x44b5_2d02_c7e1_4af6, "1.0e+23"),
        (0x3f0a_36e2_eb1c_432d, "5.0e-05"),
        (0x3eef_7510_4d55_1d69, "1.5e-05"),
        (0xa97d_74b3_8127_834c, "-7.8388678785023436e-109"),
        (0x409f_1140_02f2_4000, "1988.3125112392008"),
        (0x5937_4617_13c1_58c3, "6.0098740433793704e+121"),
        (0xba99_4d9a_35c3_72c6, "-2.0439709117636084e-26"),
        (0x15ed_6e4f_3035_e2f3, "4.6934956192400707e-203"),
        (0x41e4_b025_9e12_3297, "2776706288.5686755"),
        (0x130e_44cc_b931_5972, "6.8597391993433579e-217"),
        (0xbbb3_3779_5893_2d6b, "-4.0692935232073065e-21"),
        (0xea69_01f7_ee08_3422, "-3.9203120652002242e+204"),
        (0xbaaa_a1a6_c13c_651a, "-4.3025429151020944e-26"),
        (0xb86e_883a_367c_6b24, "-7.1780712080161952e-37"),
        (0xbf2d_de97_de35_3f7d, "-0.00022788623673841357"),
        (0xcb24_5d24_88d7_27ce, "-9.7523412617187583e+53"),
        (0x4422_eefb_bfdb_b73c, "1.7463098093867303e+20"),
        (0x1d39_7ccf_5254_89a0, "6.7535220565437868e-168"),
        (0x3d58_e8b7_c4fb_7550, "3.539789489004761e-13"),
        (0x9a19_58ef_6ae7_ef30, "-5.9653525932723318e-183"),
        (0xbe9b_0ae0_45ba_f534, "-4.0296442247927189e-07"),
        (0x517e_da0e_690a_bb58, "3.7459248691986986e+84"),
        (0x3fa9_66ec_cc33_3334, "0.049613380362279719"),
        (0x40d3_4600_8647_29ff, "19736.008195677769"),
        (0x3b07_e57b_c0f0_2946, "2.4708318733610211e-24"),
        (0xbccd_f630_dc52_56aa, "-8.3160375957868582e-16"),
        (0x42e4_e01e_aec4_1d0e, "183622559998184.44"),
        (0xfb35_dd56_f1a9_fb0b, "-3.2513041659638264e+285"),
        (0x41b0_500a_b084_aab0, "273681072.51822949"),
        (0x04ef_e455_a6b1_6cc5, "6.7021623440630037e-285"),
        (0x44d7_4108_2bfb_b751, "4.3925622524693608e+23"),
        (0x954a_3f18_a5d7_57b2, "-4.0875575270564574e-206"),
        (0xc0e7_10c6_6813_2800, "-47238.200204446912"),
        (0x5a4e_5184_d89e_d040, "1.0261596831591862e+127"),
        (0xbd8d_bea5_dfd1_75f9, "-3.3815829898230729e-12"),
        (0xb6d9_002c_ea03_a7ed, "-1.7516710983541567e-44"),
        (0x3d95_c827_4047_ae13, "4.9526190478354689e-12"),
        (0x4a1e_2eb8_2644_8f87, "1.102794234152459e+49"),
        (0x3cb2_3c1c_5f4c_b0a4, "2.5305879511870447e-16"),
        (0xb086_2d24_27e6_18c0, "-6.1285935757799138e-75"),
        (0x3b60_07b1_88a4_a4f1, "1.0607799049466847e-22"),
        (0xd7b9_1cc6_a308_14f3, "-3.8651530279320779e+114"),
        (0xbdef_2765_fbee_899d, "-2.2667445521801712e-10"),
        (0xe684_7fb6_75ea_8ce3, "-6.9681490247023794e+185"),
        (0xc4d5_6307_c3e8_ae06, "-4.0398593340069057e+23"),
        (0x0f5a_ac93_a99c_b686, "1.0486573957774145e-234"),
        (0x4000_5b06_a6b0_0000, "2.0444462797604501"),
        (0x3f96_ac8e_4854_ec49, "0.022142623104837864"),
        (0xc1b1_8382_bc55_ded4, "-293831356.33543134"),
        (0xbf93_2739_f6b6_61e0, "-0.018704324420100948"),
        (0xbc08_7ab6_c457_b649, "-1.6587853664532304e-19"),
        (0xd1f1_d21b_5dad_6e85, "-5.5391644712834902e+86"),
        (0x40b6_3484_2f41_c000, "5684.5163460820913"),
        (0x9e9e_82fb_2ba9_0411, "-3.3910013007378077e-161"),
        (0x44a1_34ef_c3d9_f657, "4.0628368896432217e+22"),
        (0xee69_c38d_5ec2_53b1, "-7.4503726219543888e+223"),
        (0xbcc1_1af6_e26a_2c03, "-4.7476827073842295e-16"),
        (0x5390_bd38_2cff_ebd9, "3.4916584635700562e+94"),
        (0x3bec_402e_9aa9_2661, "4.7858566208742556e-20"),
        (0x22a7_021d_fcd3_1bec, "9.4340031621888805e-142"),
        (0xbae9_c269_27bb_bd60, "-6.658653239719569e-25"),
        (0x4ca0_bbdf_7424_67f3, "1.3445152900482378e+61"),
        (0x406f_4f86_23e2_0000, "250.48512453213334"),
        (0xd961_41ad_a52f_41cf, "-3.5648591425515161e+122"),
        (0x3ea4_566d_0917_d6b7, "6.0610774904489524e-07"),
        (0x19d0_1c3f_d4a4_7af0, "2.369668581316165e-184"),
        (0xbb18_b461_1a14_b5af, "-5.1087929168716073e-24"),
        (0x098f_02c0_cb96_8cad, "1.2310228786337711e-262"),
        (0x4248_cb84_0e0b_eabb, "212987288599.83383"),
        (0xb549_8f26_b65d_b10b, "-5.3370067364821325e-52"),
        (0xc10f_c91d_a61a_3400, "-260387.706104666"),
        (0x2d39_abc5_888b_ccf0, "7.8763283910000319e-91"),
        (0x424f_dbab_2fa8_4052, "273658830672.5025"),
        (0xe724_c831_297b_8e75, "-7.2339356700509486e+188"),
        (0x4025_6ff8_77d8_0000, "10.718692536465824"),
        (0xed60_c47d_3e6d_9ba3, "-7.3987118615327135e+218"),
        (0xbed2_3cde_2489_4c45, "-4.3482219288125639e-06"),
        (0x51c0_a6f3_c5e9_2d18, "6.4699255492423417e+85"),
        (0x3d09_49c1_ec3c_36ae, "1.1230179131962359e-14"),
        (0x213b_19a3_14ab_ca61, "1.3246274782770694e-148"),
        (0xc249_540b_8d00_82a6, "-217568451073.02069"),
        (0x9ff6_9483_0032_86ae, "-1.0525641118553394e-154"),
        (0x401d_d736_8e50_0000, "7.4601690517738462"),
        (0x2bce_71ee_9fb2_3422, "1.1135457683187003e-97"),
        (0xbe20_73ca_bcd2_2de0, "-1.9153012288734318e-09"),
        (0xbd8f_3b38_38dc_fc37, "-3.5505907625860956e-12"),
        (0xbef2_c527_fc50_4817, "-1.7900601751171053e-05"),
        (0xd305_9f9d_d467_df10, "-8.8095703180670706e+91"),
        (0x4259_2b98_026c_ffbd, "432422259123.99591"),
        (0xf478_3871_4622_2ca0, "-1.1098367270857066e+253"),
        (0x3bae_fa9d_eddc_34c3, "3.2800262770615517e-21"),
        (0x6863_9e4b_52a2_32c1, "7.1605997459225438e+194"),
        (0x43f8_648a_7d21_6d1a, "2.812291239388287e+19"),
        (0xd2b0_eb52_54a0_42e3, "-2.1540668779287677e+90"),
        (0x42eb_6499_154a_d6c6, "240951031912118.19"),
        (0xf51c_ad47_a738_ae77, "-1.3455757411933011e+256"),
        (0xc07b_8383_54b3_8000, "-440.21956319920719"),
        (0xb72e_bd3f_9a13_033d, "-6.8919786006250462e-43"),
        (0x3c0e_edd4_4482_7f35, "2.0958319306373598e-19"),
        (0x1044_2433_316e_413e, "2.5946758681172623e-230"),
        (0xc046_bb53_ed24_0000, "-45.463498728349805"),
        (0xe6a2_8357_587e_6299, "-2.5172441690850318e+186"),
        (0x4202_cee8_15ec_ce54, "10097590973.600746"),
        (0xfb1b_a2f1_877b_67a5, "-1.0273984933282746e+285"),
        (0xbe87_842e_5929_6701, "-1.7521032853983341e-07"),
        (0x603d_b16e_3486_b761, "3.9811921870759367e+155"),
        (0x44c3_f280_1ca3_433f, "1.8839661334641278e+23"),
        (0x3055_431b_da06_9a63, "7.3449382847140191e-76"),
        (0x4399_430c_699c_12c8, "4.5507808052934707e+17"),
        (0xb1da_c5a5_714b_9e36, "-1.5516105262591025e-68"),
        (0xc393_41fd_766a_a15e, "-3.4691721131093798e+17"),
        (0xd7be_20a4_c065_4f79, "-4.6370487879991257e+114"),
        (0xc436_0d26_3941_2fa7, "-4.0677587734535334e+20"),
        (0xfef3_e4ed_a015_09c1, "-3.4106977673135428e+303"),
        (0x427e_802c_ff6f_285a, "2095991224050.522"),
        (0x7d27_bd9d_7fd1_be88, "7.5812184156908023e+294"),
        (0x3e81_9565_95bb_be87, "1.310078897513449e-07"),
        (0x8c0b_3698_ee9b_2311, "-1.187775514010171e-250"),
        (0x42f6_fbbe_1e95_d6e5, "404327716445550.31"),
        (0x9afd_2e72_157b_25ac, "-1.125198459354329e-178"),
        (0xc2a3_50a8_843e_d508, "-10618572775274.516"),
        (0x6289_ca55_0afb_4ae6, "4.752531744865671e+166"),
        (0xbcbf_28e5_feff_2369, "-4.3242852995172144e-16"),
        (0x3779_e823_8fa7_ca83, "1.8587212141667996e-41"),
        (0x40a6_f207_a747_6000, "2937.0149481110275"),
    ]

    @Test func rendersAsTheRecorderSQLiteStores() {
        for (bits, text) in Self.recorded {
            let value = Double(bitPattern: bits)
            #expect(SQLiteRealText.render(value) == text, "\(value)")
        }
    }

    /// Through the linked SQLite: a double bound to a TEXT column via `textAffinity` stores the
    /// recorder's text whatever the system SQLite renders; other values bind unchanged.
    @Test func textAffinityStoresTheRecordersText() throws {
        let connection = try SQLiteConnection(path: ":memory:")
        try connection.execute("CREATE TABLE t (v TEXT)")
        let cases: [(SQLValue, SQLValue)] = [
            (.real(9_007_199_254_740_992), .text("9007199254740992.0")),
            (.real(0.1 + 0.2), .text("0.30000000000000004")),
            (.real(5e-324), .text("4.9406564584124654e-324")),
            (.real(7), .text("7.0")),
            (.text("memo"), .text("memo")),
            (.null, .null),
        ]
        for (bound, stored) in cases {
            let rows = try connection.query("INSERT INTO t VALUES (?) RETURNING v", [SQLiteRealText.textAffinity(bound)])
            #expect(rows.first?.first == stored, "\(bound)")
        }
    }

    /// The admin browser's text filter on a REAL column: `vision_real_text` renders the stored
    /// double as SQLite 3.53's `CAST(x AS TEXT)` does.
    @Test func realTextFunctionMatchesTheRecordersCast() throws {
        let connection = try SQLiteConnection(path: ":memory:")
        try connection.registerTextFunctions()
        try connection.execute("CREATE TABLE t (v REAL)")
        let cases: [(SQLValue, SQLValue)] = [
            (.real(9_007_199_254_740_992), .text("9007199254740992.0")),
            (.real(1.0 / 3), .text("0.33333333333333332")),
            (.real(0.25), .text("0.25")),
            (.real(.infinity), .text("Inf")),
            (.null, .null),
        ]
        for (stored, text) in cases {
            try connection.execute("DELETE FROM t")
            _ = try connection.query("INSERT INTO t VALUES (?)", [stored])
            #expect(try connection.scalar("SELECT vision_real_text(v) FROM t") == text, "\(stored)")
        }
    }

    /// The admin row-version token and the rollback snapshot: `vision_real_literal` writes a
    /// double as SQLite 3.53's `quote()` and `json_object` do (values recorded from Bun).
    @Test func realLiteralFunctionMatchesTheRecordersQuoteAndJSON() throws {
        let connection = try SQLiteConnection(path: ":memory:")
        try connection.registerTextFunctions()
        let quoted: [(SQLValue, SQLValue)] = [
            (.real(9_007_199_254_740_992), .text("9007199254740992.0")),
            (.real(1.0 / 3), .text("0.33333333333333332")),
            (.real(5), .text("5.0")),
            (.real(.infinity), .text("9.0e+999")),
            (.text("x"), .text("x")),
            (.null, .null),
        ]
        for (value, text) in quoted {
            #expect(try connection.scalar("SELECT vision_real_literal(?)", [value]) == text, "\(value)")
        }
        #expect(
            try connection.scalar("SELECT json_object('a', json(vision_real_literal(?)))", [.real(1.0 / 3)])
                == .text("{\"a\":0.33333333333333332}"))
    }

    @Test func refusesNonFiniteValues() {
        #expect(SQLiteRealText.render(.nan) == nil)
        #expect(SQLiteRealText.render(.infinity) == nil)
        #expect(SQLiteRealText.render(-.infinity) == nil)
    }
}
