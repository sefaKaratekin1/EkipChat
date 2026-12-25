class SchoolInfo {
  final String code;
  final String name;
  final String shortName;
  final String city;
  final String district;

  const SchoolInfo({
    required this.code,
    required this.name,
    required this.shortName,
    required this.city,
    required this.district,
  });

  String get displayLabel => '$name ($district)';
}

/// Curated list of high schools in Osmaniye, Adana, and Hatay.
/// Featured quick-switch schools are DBFL and TOBB.
class SchoolsData {
  SchoolsData._();

  static const String dbflCode = 'osmaniye_dbfl';
  static const String tobbCode = 'osmaniye_tobb';
  static const String demoCode = 'demo';
  static const SchoolInfo demoSchool = SchoolInfo(
    code: demoCode,
    name: 'DEMO',
    shortName: 'DEMO',
    city: 'Demo',
    district: 'Demo',
  );

  static const List<String> cities = ['Osmaniye', 'Adana', 'Hatay'];

  static const List<SchoolInfo> all = [
    // Featured (Osmaniye)
    SchoolInfo(
      code: dbflCode,
      name: 'Devlet Bahçeli Fen Lisesi',
      shortName: 'DBFL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: tobbCode,
      name: 'TOBB Osmaniye Fen Lisesi',
      shortName: 'TOBB',
      city: 'Osmaniye',
      district: 'Merkez',
    ),

    // Osmaniye (Merkez & İlçeler)
    SchoolInfo(
      code: 'osmaniye_toscelik_sbl',
      name: 'Tosçelik Sosyal Bilimler Lisesi',
      shortName: 'Tosçelik SBL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_hasan_aybaba_al',
      name: 'Hasan Aybaba Anadolu Lisesi',
      shortName: 'HAAL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_farabi_al',
      name: 'Farabi Anadolu Lisesi',
      shortName: 'Farabi AL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_anadolu_lisesi',
      name: 'Osmaniye Anadolu Lisesi',
      shortName: 'OAL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_ataturk_al',
      name: 'Atatürk Anadolu Lisesi',
      shortName: 'Atatürk AL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_cumhuriyet_al',
      name: 'Cumhuriyet Anadolu Lisesi',
      shortName: 'Cumhuriyet AL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_sehit_mehmet_karacatilki_aihl',
      name: 'Şehit Mehmet Karacatilki Anadolu İmam Hatip Lisesi',
      shortName: 'ŞMK AİHL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_sehit_hayrettin_mennan_kaihl',
      name: 'Şehit Hayrettin Mennan Kız Anadolu İmam Hatip Lisesi',
      shortName: 'ŞHM KAİHL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_abdurrahman_keskiner_gsl',
      name: 'Abdurrahman Keskiner Güzel Sanatlar Lisesi',
      shortName: 'AK GSL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_spor_lisesi',
      name: 'Osmaniye Spor Lisesi',
      shortName: 'OSL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_merkez_mtal',
      name: 'Osmaniye Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'Osmaniye MTAL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_80yil_al',
      name: '80. Yıl Anadolu Lisesi',
      shortName: '80. Yıl AL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_dervispasa_al',
      name: 'Dervişpaşa Anadolu Lisesi',
      shortName: 'Dervişpaşa AL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_ibni_sina_al',
      name: 'İbn-i Sina Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'İbn-i Sina MTAL',
      city: 'Osmaniye',
      district: 'Merkez',
    ),
    SchoolInfo(
      code: 'osmaniye_kadirli_fl',
      name: 'Şehit Muhammet Mustafa Karabörk Fen Lisesi',
      shortName: 'Kadirli FL',
      city: 'Osmaniye',
      district: 'Kadirli',
    ),
    SchoolInfo(
      code: 'osmaniye_kadirli_gulten_ali_ziyan_al',
      name: 'Gülten-Ali Ziyan Anadolu Lisesi',
      shortName: 'GAZAL',
      city: 'Osmaniye',
      district: 'Kadirli',
    ),
    SchoolInfo(
      code: 'osmaniye_kadirli_ataturk_al',
      name: 'Kadirli Atatürk Anadolu Lisesi',
      shortName: 'Kadirli AAL',
      city: 'Osmaniye',
      district: 'Kadirli',
    ),
    SchoolInfo(
      code: 'osmaniye_kadirli_anadolu_lisesi',
      name: 'Kadirli Anadolu Lisesi',
      shortName: 'Kadirli AL',
      city: 'Osmaniye',
      district: 'Kadirli',
    ),
    SchoolInfo(
      code: 'osmaniye_kadirli_mtal',
      name: 'Kadirli Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'Kadirli MTAL',
      city: 'Osmaniye',
      district: 'Kadirli',
    ),
    SchoolInfo(
      code: 'osmaniye_kadirli_aihl',
      name: 'Kadirli Anadolu İmam Hatip Lisesi',
      shortName: 'Kadirli AİHL',
      city: 'Osmaniye',
      district: 'Kadirli',
    ),
    SchoolInfo(
      code: 'osmaniye_duzici_fl',
      name: 'Düziçi Fen Lisesi',
      shortName: 'Düziçi FL',
      city: 'Osmaniye',
      district: 'Düziçi',
    ),
    SchoolInfo(
      code: 'osmaniye_duzici_al',
      name: 'Düziçi Anadolu Lisesi',
      shortName: 'Düziçi AL',
      city: 'Osmaniye',
      district: 'Düziçi',
    ),
    SchoolInfo(
      code: 'osmaniye_duzici_sbl',
      name: 'Düziçi Karacaoğlan Anadolu Lisesi',
      shortName: 'Karacaoğlan AL',
      city: 'Osmaniye',
      district: 'Düziçi',
    ),
    SchoolInfo(
      code: 'osmaniye_duzici_mtal',
      name: 'Düziçi Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'Düziçi MTAL',
      city: 'Osmaniye',
      district: 'Düziçi',
    ),
    SchoolInfo(
      code: 'osmaniye_duzici_aihl',
      name: 'Düziçi Anadolu İmam Hatip Lisesi',
      shortName: 'Düziçi AİHL',
      city: 'Osmaniye',
      district: 'Düziçi',
    ),
    SchoolInfo(
      code: 'osmaniye_bahce_al',
      name: 'Bahçe Anadolu Lisesi',
      shortName: 'Bahçe AL',
      city: 'Osmaniye',
      district: 'Bahçe',
    ),
    SchoolInfo(
      code: 'osmaniye_bahce_mtal',
      name: 'Bahçe Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'Bahçe MTAL',
      city: 'Osmaniye',
      district: 'Bahçe',
    ),
    SchoolInfo(
      code: 'osmaniye_bahce_aihl',
      name: 'Bahçe Anadolu İmam Hatip Lisesi',
      shortName: 'Bahçe AİHL',
      city: 'Osmaniye',
      district: 'Bahçe',
    ),
    SchoolInfo(
      code: 'osmaniye_toprakkale_al',
      name: 'Toprakkale Anadolu Lisesi',
      shortName: 'Toprakkale AL',
      city: 'Osmaniye',
      district: 'Toprakkale',
    ),
    SchoolInfo(
      code: 'osmaniye_toprakkale_mtal',
      name: 'Toprakkale Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'Toprakkale MTAL',
      city: 'Osmaniye',
      district: 'Toprakkale',
    ),
    SchoolInfo(
      code: 'osmaniye_hasanbeyli_cpal',
      name: 'Hasanbeyli Çok Programlı Anadolu Lisesi',
      shortName: 'Hasanbeyli ÇPAL',
      city: 'Osmaniye',
      district: 'Hasanbeyli',
    ),
    SchoolInfo(
      code: 'osmaniye_sumbas_cpal',
      name: 'Sumbas Çok Programlı Anadolu Lisesi',
      shortName: 'Sumbas ÇPAL',
      city: 'Osmaniye',
      district: 'Sumbas',
    ),
    SchoolInfo(
      code: 'osmaniye_sumbas_al',
      name: 'Sumbas Mehmetli Anadolu Lisesi',
      shortName: 'Mehmetli AL',
      city: 'Osmaniye',
      district: 'Sumbas',
    ),

    // Adana
    SchoolInfo(
      code: 'adana_fen_lisesi',
      name: 'Adana Fen Lisesi',
      shortName: 'AFL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_seyhan_bist_fl',
      name: 'Seyhan Borsa İstanbul Fen Lisesi',
      shortName: 'SBİFL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_kozan_fl',
      name: 'Kozan Fen Lisesi',
      shortName: 'Kozan FL',
      city: 'Adana',
      district: 'Kozan',
    ),
    SchoolInfo(
      code: 'adana_ceyhan_fl',
      name: 'Eczacı Bahattin-Sevinç Erdinç Fen Lisesi',
      shortName: 'Ceyhan FL',
      city: 'Adana',
      district: 'Ceyhan',
    ),
    SchoolInfo(
      code: 'adana_imamoglu_fl',
      name: 'İmamoğlu Lokman Hekim Fen Lisesi',
      shortName: 'İmamoğlu FL',
      city: 'Adana',
      district: 'İmamoğlu',
    ),
    SchoolInfo(
      code: 'adana_anadolu_lisesi',
      name: 'Adana Anadolu Lisesi',
      shortName: 'AAL',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_ceas_al',
      name: 'ÇEAS Anadolu Lisesi',
      shortName: 'ÇEAS AL',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_ismail_safa_ozler_al',
      name: 'İsmail Safa Özler Anadolu Lisesi',
      shortName: 'İSÖAL',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_piri_reis_al',
      name: 'Piri Reis Anadolu Lisesi',
      shortName: 'Piri Reis AL',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_sungurbey_al',
      name: 'Sungurbey Anadolu Lisesi',
      shortName: 'Sungurbey AL',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_kiz_lisesi',
      name: 'Adana Kız Lisesi',
      shortName: 'AKL',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_erkek_al',
      name: 'Adana Erkek Anadolu Lisesi',
      shortName: 'AEAL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_gazi_al',
      name: 'Gazi Anadolu Lisesi',
      shortName: 'Gazi AL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_danisment_gazi_al',
      name: 'Seyhan Danişment Gazi Anadolu Lisesi',
      shortName: 'Danişment Gazi AL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_fatih_al',
      name: 'Seyhan Fatih Anadolu Lisesi',
      shortName: 'Fatih AL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_seyhan_rotary_al',
      name: 'Seyhan Rotary Anadolu Lisesi',
      shortName: 'Rotary AL',
      city: 'Adana',
      district: 'Yüreğir',
    ),
    SchoolInfo(
      code: 'adana_75yil_al',
      name: '75. Yıl Anadolu Lisesi',
      shortName: '75. Yıl AL',
      city: 'Adana',
      district: 'Yüreğir',
    ),
    SchoolInfo(
      code: 'adana_karsiyaka_ataturk_al',
      name: 'Karşıyaka Atatürk Anadolu Lisesi',
      shortName: 'KAAL',
      city: 'Adana',
      district: 'Yüreğir',
    ),
    SchoolInfo(
      code: 'adana_ato_al',
      name: 'Adana Ticaret Odası Anadolu Lisesi',
      shortName: 'ATO AL',
      city: 'Adana',
      district: 'Sarıçam',
    ),
    SchoolInfo(
      code: 'adana_bahtiyar_vahabzade_sbl',
      name: 'Bahtiyar Vahabzade Sosyal Bilimler Lisesi',
      shortName: 'BV SBL',
      city: 'Adana',
      district: 'Sarıçam',
    ),
    SchoolInfo(
      code: 'adana_saricam_al',
      name: 'Sarıçam Anadolu Lisesi',
      shortName: 'Sarıçam AL',
      city: 'Adana',
      district: 'Sarıçam',
    ),
    SchoolInfo(
      code: 'adana_ceyhan_al',
      name: 'Ceyhan Anadolu Lisesi',
      shortName: 'Ceyhan AL',
      city: 'Adana',
      district: 'Ceyhan',
    ),
    SchoolInfo(
      code: 'adana_ceyhan_halil_ciftci_al',
      name: 'Halil Çiftçi Anadolu Lisesi',
      shortName: 'Halil Çiftçi AL',
      city: 'Adana',
      district: 'Ceyhan',
    ),
    SchoolInfo(
      code: 'adana_kozan_al',
      name: 'Kozan Anadolu Lisesi',
      shortName: 'Kozan AL',
      city: 'Adana',
      district: 'Kozan',
    ),
    SchoolInfo(
      code: 'adana_kozan_yusuf_baysal_al',
      name: 'Kozan Yusuf Baysal Anadolu Lisesi',
      shortName: 'Yusuf Baysal AL',
      city: 'Adana',
      district: 'Kozan',
    ),
    SchoolInfo(
      code: 'adana_imamoglu_al',
      name: 'İmamoğlu Anadolu Lisesi',
      shortName: 'İmamoğlu AL',
      city: 'Adana',
      district: 'İmamoğlu',
    ),
    SchoolInfo(
      code: 'adana_karatas_al',
      name: 'Karataş Anadolu Lisesi',
      shortName: 'Karataş AL',
      city: 'Adana',
      district: 'Karataş',
    ),
    SchoolInfo(
      code: 'adana_karaisali_al',
      name: 'Karaisalı Anadolu Lisesi',
      shortName: 'Karaisalı AL',
      city: 'Adana',
      district: 'Karaisalı',
    ),
    SchoolInfo(
      code: 'adana_pozanti_al',
      name: 'Pozantı Türkan İrfan Akün Anadolu Lisesi',
      shortName: 'Pozantı AL',
      city: 'Adana',
      district: 'Pozantı',
    ),
    SchoolInfo(
      code: 'adana_tufanbeyli_al',
      name: 'Tufanbeyli Anadolu Lisesi',
      shortName: 'Tufanbeyli AL',
      city: 'Adana',
      district: 'Tufanbeyli',
    ),
    SchoolInfo(
      code: 'adana_feke_al',
      name: 'Feke Anadolu Lisesi',
      shortName: 'Feke AL',
      city: 'Adana',
      district: 'Feke',
    ),
    SchoolInfo(
      code: 'adana_aladag_cpal',
      name: 'Aladağ Çok Programlı Anadolu Lisesi',
      shortName: 'Aladağ ÇPAL',
      city: 'Adana',
      district: 'Aladağ',
    ),
    SchoolInfo(
      code: 'adana_saimbeyli_cpal',
      name: 'Saimbeyli Çok Programlı Anadolu Lisesi',
      shortName: 'Saimbeyli ÇPAL',
      city: 'Adana',
      district: 'Saimbeyli',
    ),
    SchoolInfo(
      code: 'adana_yumurtalik_cpal',
      name: 'Yumurtalık Çok Programlı Anadolu Lisesi',
      shortName: 'Yumurtalık ÇPAL',
      city: 'Adana',
      district: 'Yumurtalık',
    ),
    SchoolInfo(
      code: 'adana_kivanc_aihl',
      name: 'Adana Kıvanç Anadolu İmam Hatip Lisesi',
      shortName: 'Kıvanç AİHL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_seyhan_mtal',
      name: 'Adana Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'Adana MTAL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_bora_suelkan_mtal',
      name: 'Şehit Bora Süelkan Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'Bora Süelkan MTAL',
      city: 'Adana',
      district: 'Seyhan',
    ),
    SchoolInfo(
      code: 'adana_yuregir_bist_mtal',
      name: 'Yüreğir Borsa İstanbul Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'Yüreğir BİST MTAL',
      city: 'Adana',
      district: 'Yüreğir',
    ),
    SchoolInfo(
      code: 'adana_cukurova_gsl',
      name: 'Çukurova Güzel Sanatlar Lisesi',
      shortName: 'Çukurova GSL',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_spor_lisesi',
      name: 'Adana Spor Lisesi',
      shortName: 'Adana Spor L.',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_ozel_ted',
      name: 'TED Adana Koleji',
      shortName: 'TED Adana',
      city: 'Adana',
      district: 'Sarıçam',
    ),
    SchoolInfo(
      code: 'adana_ozel_bahcesehir',
      name: 'Adana Bahçeşehir Koleji',
      shortName: 'Bahçeşehir Adana',
      city: 'Adana',
      district: 'Çukurova',
    ),
    SchoolInfo(
      code: 'adana_ozel_bilfen',
      name: 'Adana Bilfen Koleji',
      shortName: 'Bilfen Adana',
      city: 'Adana',
      district: 'Çukurova',
    ),

    // Hatay
    SchoolInfo(
      code: 'hatay_fen_lisesi',
      name: 'Hatay Fen Lisesi',
      shortName: 'HFL',
      city: 'Hatay',
      district: 'Antakya',
    ),
    SchoolInfo(
      code: 'hatay_iskenderun_toscelik_fl',
      name: 'İskenderun Tosçelik Fen Lisesi',
      shortName: 'Tosçelik FL',
      city: 'Hatay',
      district: 'İskenderun',
    ),
    SchoolInfo(
      code: 'hatay_dortyol_fl',
      name: 'Dörtyol Fen Lisesi',
      shortName: 'Dörtyol FL',
      city: 'Hatay',
      district: 'Dörtyol',
    ),
    SchoolInfo(
      code: 'hatay_payas_fl',
      name: 'Payas Fen Lisesi',
      shortName: 'Payas FL',
      city: 'Hatay',
      district: 'Payas',
    ),
    SchoolInfo(
      code: 'hatay_erzin_fl',
      name: 'Erzin Fen Lisesi',
      shortName: 'Erzin FL',
      city: 'Hatay',
      district: 'Erzin',
    ),
    SchoolInfo(
      code: 'hatay_samandag_mevlut_gumus_fl',
      name: 'Mevlüt Gümüş Fen Lisesi',
      shortName: 'Mevlüt Gümüş FL',
      city: 'Hatay',
      district: 'Samandağ',
    ),
    SchoolInfo(
      code: 'hatay_kirikhan_recep_atakas_fl',
      name: 'Recep Atakaş Fen Lisesi',
      shortName: 'Kırıkhan FL',
      city: 'Hatay',
      district: 'Kırıkhan',
    ),
    SchoolInfo(
      code: 'hatay_altinozu_fl',
      name: 'Altınözü Fen Lisesi',
      shortName: 'Altınözü FL',
      city: 'Hatay',
      district: 'Altınözü',
    ),
    SchoolInfo(
      code: 'hatay_reyhanli_fl',
      name: 'Reyhanlı Fen Lisesi',
      shortName: 'Reyhanlı FL',
      city: 'Hatay',
      district: 'Reyhanlı',
    ),
    SchoolInfo(
      code: 'hatay_nihal_turgut_anlar_al',
      name: 'Nihal-Turgut Anlar Anadolu Lisesi',
      shortName: 'NTAAL',
      city: 'Hatay',
      district: 'Antakya',
    ),
    SchoolInfo(
      code: 'hatay_husnu_ozyegin_al',
      name: 'Hüsnü Özyeğin Anadolu Lisesi',
      shortName: 'HÖAL',
      city: 'Hatay',
      district: 'Antakya',
    ),
    SchoolInfo(
      code: 'hatay_osman_otken_al',
      name: 'Osman Ötken Anadolu Lisesi',
      shortName: 'OOAL',
      city: 'Hatay',
      district: 'Antakya',
    ),
    SchoolInfo(
      code: 'hatay_huseyin_ozbugday_al',
      name: 'Hüseyin Özbuğday Anadolu Lisesi',
      shortName: 'Hüseyin Özbuğday AL',
      city: 'Hatay',
      district: 'Antakya',
    ),
    SchoolInfo(
      code: 'hatay_antakya_hz_ayse_kaihl',
      name: 'Antakya Hz. Ayşe Kız Anadolu İmam Hatip Lisesi',
      shortName: 'Hz. Ayşe KAİHL',
      city: 'Hatay',
      district: 'Antakya',
    ),
    SchoolInfo(
      code: 'hatay_antakya_tobb_aihl',
      name: 'Antakya TOBB Anadolu İmam Hatip Lisesi',
      shortName: 'Antakya TOBB AİHL',
      city: 'Hatay',
      district: 'Antakya',
    ),
    SchoolInfo(
      code: 'hatay_selim_nevzat_sahin_al',
      name: 'Selim Nevzat Şahin Anadolu Lisesi',
      shortName: 'SNSAL',
      city: 'Hatay',
      district: 'Defne',
    ),
    SchoolInfo(
      code: 'hatay_defne_al',
      name: 'Defne Anadolu Lisesi',
      shortName: 'Defne AL',
      city: 'Hatay',
      district: 'Defne',
    ),
    SchoolInfo(
      code: 'hatay_istiklal_makzume_al',
      name: 'İstiklal Makzume Anadolu Lisesi',
      shortName: 'İMAL',
      city: 'Hatay',
      district: 'İskenderun',
    ),
    SchoolInfo(
      code: 'hatay_iskenderun_al',
      name: 'İskenderun Anadolu Lisesi',
      shortName: 'İskenderun AL',
      city: 'Hatay',
      district: 'İskenderun',
    ),
    SchoolInfo(
      code: 'hatay_iskenderun_cumhuriyet_al',
      name: 'İskenderun Cumhuriyet Anadolu Lisesi',
      shortName: 'İCAL',
      city: 'Hatay',
      district: 'İskenderun',
    ),
    SchoolInfo(
      code: 'hatay_iskenderun_mtal',
      name: 'İskenderun Mesleki ve Teknik Anadolu Lisesi',
      shortName: 'İskenderun MTAL',
      city: 'Hatay',
      district: 'İskenderun',
    ),
    SchoolInfo(
      code: 'hatay_dortyol_suleyman_demirel_al',
      name: 'Süleyman Demirel Anadolu Lisesi',
      shortName: 'Dörtyol SDAL',
      city: 'Hatay',
      district: 'Dörtyol',
    ),
    SchoolInfo(
      code: 'hatay_dortyol_mevlana_aihl',
      name: 'Dörtyol Mevlana Anadolu İmam Hatip Lisesi',
      shortName: 'Mevlana AİHL',
      city: 'Hatay',
      district: 'Dörtyol',
    ),
    SchoolInfo(
      code: 'hatay_dortyol_al',
      name: 'Dörtyol Anadolu Lisesi',
      shortName: 'Dörtyol AL',
      city: 'Hatay',
      district: 'Dörtyol',
    ),
    SchoolInfo(
      code: 'hatay_dortyol_ataturk_al',
      name: 'Dörtyol Atatürk Anadolu Lisesi',
      shortName: 'Dörtyol AAL',
      city: 'Hatay',
      district: 'Dörtyol',
    ),
    SchoolInfo(
      code: 'hatay_erzin_al',
      name: 'Erzin Anadolu Lisesi',
      shortName: 'Erzin AL',
      city: 'Hatay',
      district: 'Erzin',
    ),
    SchoolInfo(
      code: 'hatay_payas_al',
      name: 'Payas Anadolu Lisesi',
      shortName: 'Payas AL',
      city: 'Hatay',
      district: 'Payas',
    ),
    SchoolInfo(
      code: 'hatay_samandag_al',
      name: 'Samandağ Anadolu Lisesi',
      shortName: 'Samandağ AL',
      city: 'Hatay',
      district: 'Samandağ',
    ),
    SchoolInfo(
      code: 'hatay_kirikhan_al',
      name: 'Kırıkhan Anadolu Lisesi',
      shortName: 'Kırıkhan AL',
      city: 'Hatay',
      district: 'Kırıkhan',
    ),
    SchoolInfo(
      code: 'hatay_reyhanli_al',
      name: 'Reyhanlı Anadolu Lisesi',
      shortName: 'Reyhanlı AL',
      city: 'Hatay',
      district: 'Reyhanlı',
    ),
    SchoolInfo(
      code: 'hatay_belen_al',
      name: 'Belen Anadolu Lisesi',
      shortName: 'Belen AL',
      city: 'Hatay',
      district: 'Belen',
    ),
    SchoolInfo(
      code: 'hatay_arsuz_al',
      name: 'Arsuz Anadolu Lisesi',
      shortName: 'Arsuz AL',
      city: 'Hatay',
      district: 'Arsuz',
    ),
    SchoolInfo(
      code: 'hatay_altinozu_al',
      name: 'Altınözü Anadolu Lisesi',
      shortName: 'Altınözü AL',
      city: 'Hatay',
      district: 'Altınözü',
    ),
    SchoolInfo(
      code: 'hatay_hassa_al',
      name: 'Hassa Anadolu Lisesi',
      shortName: 'Hassa AL',
      city: 'Hatay',
      district: 'Hassa',
    ),
    SchoolInfo(
      code: 'hatay_kumlu_cpal',
      name: 'Kumlu Çok Programlı Anadolu Lisesi',
      shortName: 'Kumlu ÇPAL',
      city: 'Hatay',
      district: 'Kumlu',
    ),
    SchoolInfo(
      code: 'hatay_yayladagi_al',
      name: 'Yayladağı Anadolu Lisesi',
      shortName: 'Yayladağı AL',
      city: 'Hatay',
      district: 'Yayladağı',
    ),
    SchoolInfo(
      code: 'hatay_ozel_ted',
      name: 'TED Hatay Koleji',
      shortName: 'TED Hatay',
      city: 'Hatay',
      district: 'Antakya',
    ),
    SchoolInfo(
      code: 'hatay_ozel_bahcesehir',
      name: 'Hatay Bahçeşehir Koleji',
      shortName: 'Bahçeşehir Hatay',
      city: 'Hatay',
      district: 'İskenderun',
    ),
    SchoolInfo(
      code: 'diger_lise',
      name: 'Diğer Lise (Osmaniye / Adana / Hatay)',
      shortName: 'Diğer',
      city: 'Osmaniye',
      district: 'Diğer',
    ),
  ];

  static final Map<String, SchoolInfo> _byCode = {
    for (final s in all) s.code: s,
  };

  static SchoolInfo? byCode(String? code) {
    if (code == null || code.trim().isEmpty) return null;
    final trimmed = code.trim();
    if (trimmed.toLowerCase() == demoCode) return demoSchool;
    return _byCode[trimmed];
  }

  static String shortLabel(String? code) {
    return byCode(code)?.shortName ?? 'Okul Seç';
  }

  static String fullLabel(String? code) {
    return byCode(code)?.name ?? 'Okul Seçilmedi';
  }

  static bool isValidCode(String? code) => byCode(code) != null;

  static List<SchoolInfo> filter({String? city, String query = ''}) {
    final q = query.trim().toLowerCase();
    return all.where((s) {
      if (city != null && city.isNotEmpty && city != 'Tümü' && s.city != city) {
        return false;
      }
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) ||
          s.shortName.toLowerCase().contains(q) ||
          s.district.toLowerCase().contains(q) ||
          s.city.toLowerCase().contains(q);
    }).toList();
  }
}
