# Tietosuojaseloste

<p align="center">
  <a href="../../PRIVACY.md">English</a> ·
  <a href="../bg/PRIVACY.md">Български</a> ·
  <a href="../de/PRIVACY.md">Deutsch</a> ·
  <a href="../es/PRIVACY.md">Español</a> ·
  <strong>Suomi</strong> ·
  <a href="../fr/PRIVACY.md">Français</a> ·
  <a href="../it/PRIVACY.md">Italiano</a> ·
  <a href="../ja/PRIVACY.md">日本語</a> ·
  <a href="../ko/PRIVACY.md">한국어</a> ·
  <a href="../pt/PRIVACY.md">Português (Brasil)</a> ·
  <a href="../ru/PRIVACY.md">Русский</a> ·
  <a href="../uk/PRIVACY.md">Українська</a> ·
  <a href="../zh-Hans/PRIVACY.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="CONTRIBUTING.md">Osallistuminen</a> · <a href="SECURITY.md">Tietoturva</a>
</p>

**Matkailumaihin pysyy sinun omana.**

Viimeisin päivitys: 28. joulukuuta 2026 · [mapsake.app/privacy](https://mapsake.app/fi/privacy)

**Lyhyt versio:** Mapsake toimii ensisijaisesti paikallisesti ja asettaa yksityisyyden etusijalle. Matkatietojesi ensisijainen versio tallennetaan laitteellesi ja mahdollisuuksien mukaan yksityiseen iCloud-tietokantaasi. Valinnaiset jakamis-, palaute-, lisätieto-, tuonti- ja tekoälyavustajien etäkäyttötoiminnot ovat joko pois käytöstä tai käyttäjän käynnistämiä. Ne kuvataan alla. Sovelluksessa ei ole mainos-SDK:ta, se ei edellytä Mapsake-tiliä eikä myy tietojasi.

## Mitä sovellus tallentaa ja missä

Kaikki, jonka luot sovelluksessa - paikat, joita merkitset **käyty**, **asuttu**, tai **seuraavaksi**, sekä päivämäärät, muistiinpanot, matkat, asetukset ja tuodut tiedot - tallennetaan paikallisesti laitteellesi. Kun iCloud on käytettävissä, Mapsake synkronoi tuetut tietueet myös yksityisen CloudKit-tietokantasi kautta, jotta Apple-laitteesi voivat käyttää samoja tietoja. Apple käsittelee näitä tietoja Applen ehtojen mukaisesti.

Mapsake ei ylläpidä kehittäjän selväkielistä tietokantaa kaikkien käyttäjien matkahistorioista. Laitteen tunnistetiedot ja suojausasetukset tallennetaan Applen alustojen tallennusratkaisuilla, kuten Avainnipulla ja UserDefaultsilla. Laitteesi ja iCloud pysyvät ensisijaisina tietolähteinä, ellet tarkoituksella käytä jotakin alla kuvatuista valinnaisista jakamis- tai palvelutoiminnoista.

## Kuvaus & sijainti

Jos tuot paikkoja kuvakirjastostasi, sovellus lukee kuviin tallennetut sijaintitiedot selvittääkseen, missä kuvat on otettu. Tämä tapahtuu **laitoksesi**. Emme koskaan vastaanota valokuviasi tai niiden sijainteja. Sijaintien muuntaminen paikannimiksi voi hyödyntää Applen omia palveluita Applen tietosuojakäytäntöjen mukaisesti.

## Käyty

Mapsake 1.15 -versiosta alkaen voit ottaa Movement-toiminnon käyttöön erikseen iPhonella tai Apple Watchilla. Kun annat sijaintiluvan, se tallentaa tarkkoja sijaintihavaintoja, reittejä, pysähdyksiä, aikaleimoja, tarkkuustietoja sekä tuettuja liike- tai askeltietoja myös sovelluksen ollessa taustalla. Tallennus on pois käytöstä, kunnes otat sen käyttöön. Voit keskeyttää tallennuksen sekä hallita tallennuksen laatua ja tietojen säilytysaikaa.

Movement-historia ja yksityiset paikannimet tallennetaan laitteellesi ja synkronoidaan olemassa olevan yksityisen iCloud-tietokantasi kautta, kun se on käytettävissä. Watchin tallenteet siirretään pariksi liitettyyn iPhoneen, ja ne säilyvät Watchissa, kunnes puhelin vahvistaa pysyvän tallennuksen. Mapsake lähettää nämä reitit tai yksityiset nimet kehittäjänsä palvelimille vain, jos liität palautteeseen nimenomaisesti yksityiskohtaisia Movement-tietoja. Niitä ei sisällytetä Friends-toimintoon, julkisiin karttoihin, widgetteihin eikä tekoälyavustajien etäkäyttöön. Kartat käyttävät Applen palveluita Applen ehtojen mukaisesti. Movement selvittää kaupunkien nimet sovelluksen mukana toimitetuista maantieteellisistä tiedoista.

Jos valitset automaattiset Atlas-käynnit, merkittävät pysähdykset voivat lisätä tai täydentää automaattisesti luotuja paikkatietueita. Nämä Atlas-tietueet noudattavat nykyisiä jakamis- ja tekoälykäyttöasetuksiasi. Automaattisten käyntien poistaminen käytöstä säilyttää yksityisen Movement-historian saatavilla luomatta uusia Atlas-tietueita.

Vanhempi historia voi säilyttää yksinkertaistetut, aikaleimatut reitit ja tilastot samalla, kun osa alkuperäisistä havainnoista poistetaan. Voit viedä täydellisen Movement-varmuuskopion ZIP-muodossa, reitit GPX-muodossa tai aikajanan CSV-muodossa sekä poistaa ajanjakson tai tallennetun Movement-historian. Pelkkiä paikkoja sisältävät viennit eivät sisällä Movement-reittejä tai yksityisiä nimiä. Movement-tietojen poistaminen säilyttää olemassa olevat Atlas-tietueet. Omat viedyt varmuuskopiosi pysyvät hallinnassasi.

## Kuvaile Apple Intelligence:llä

Mapsake 1.15 -versiosta alkaen voit kuvailla muutoksia Record-toiminnossa yhteensopivilla laitteilla ja tuetuilla kielillä. Applen laitteessa toimivat Foundation Models -mallit tulkitsevat tekstisi, nykyisen luettelon, päivämäärän, sovelluksen kielen ja mahdolliset vastauksesi tarkentaviin kysymyksiin. Mapsake selvittää paikannimet sovelluksen mukana toimitetuista tiedoista ja näyttää esikatselun ennen kuin hyväksyt muutoksen. Tallennettua kartastoasi tai kuvakirjastoasi ei lähetetä mallille.

Äänisyöttö alkaa, kun valitset mikrofonin. Mapsake edellyttää laitteessa toimivaa puheentunnistusta, ei tallenna äänityksiä eikä lähetä ääntä verkkoon. Se päättää pyynnön tauon jälkeen ja voi kuunnella vastausta uudelleen, jos äänipyyntösi tarvitsee tarkennusta. Näytön sulkeminen, peruminen tai sovelluksesta poistuminen lopettaa kuuntelun. Voit myös kirjoittaa. Tämä toiminto ei ota tekoälyavustajien etäkäyttöä käyttöön eikä ota yhteyttä kolmannen osapuolen tekoälypalveluntarjoajaan.

## Etäkäyttö tekoälylle

Tekoälyavustajien etäkäyttö on oletusarvoisesti pois käytöstä. Ennen sen käyttöönottoa Mapsake selittää tietojen kulun ja pyytää nimenomaisen luvan. Tämän jälkeen sinun on luotava kertakäyttöinen pariliitoskoodi ja yhdistettävä sillä ChatGPT, Claude tai muu yhteensopiva Model Context Protocol -asiakas.

Kun toiminto on käytössä, Mapsake luo tilapäisen lukumallin valitsemistasi matkatietoluokista. Malli salataan laitteellasi, ja salatut osat tallennetaan julkiseen iCloudin CloudKit-tietokantaasi enintään 45 päiväksi. Vanhat versiot korvataan tietueen muuttuessa. Välityksen metatiedot, salatut pyynnöt, tulokset ja yhteyden käyttöoikeudet säilyvät vain yhteyden toiminnan edellyttämän ajan. Niillä on päättymisaika silloin, kun se on käytännöllistä, ja ne poistetaan tai mitätöidään, kun poistat etäkäytön käytöstä tai katkaiset avustajien yhteydet.

Todennetun pyynnön yhteydessä Mapsaken välityspalvelu purkaa valittujen tietojen salauksen palvelimen muistissa vain pyynnön käsittelyn ajaksi ja lähettää pyydetyn vastauksen yhdistämällesi kolmannen osapuolen tekoälypalveluntarjoajalle. Mapsake ei säilytä toista selväkielistä matkahistoriatietokantaa. Kun vastaus saapuu valitsemallesi palveluntarjoajalle, se käsittelee vastausta omien tietosuojaehtojensa mukaisesti. Passin sirun tietoja, passikuvia, alkuperäisiä valokuvia tai raakoja valokuvametatietoja ei koskaan sisällytetä. Muistiinpanoille, kuvamäärille ja päivämäärille, passileimoille, muokkauksille, tuonneille ja vienneille on kullekin erilliset hallintatoiminnot.

Välityspalvelu edellyttää lähteen mukaan suodatettuja tietoja yhteensopivasta Mapsake-versiosta. Vanhemmat versiot eivät voi toimittaa tietoja tekoälyavustajien etäkäyttöön. Googlesta peräisin olevat tietueet, Googlen ja muiden lähteiden tietoja yhdistävät tietueet sekä tietueet, joiden alkuperää ei voida varmistaa, suljetaan pois tekoälyvastauksista, kokonaismääristä, muokkauksista, tuonneista ja vienneistä. Tekoälyn kokonaismääriin lasketaan vain soveltuvat tietueet, joten määrät voivat olla pienempiä kuin sovelluksessasi näkyvät kokonaismäärät.

Etänä tehdyt kirjoituspyynnöt jonotetaan takaisin Mapsakeen ja tarkistetaan nykyistä ensisijaista tietuetta vasten. Arkaluonteiset muutokset vaativat täsmällisen, uuden vahvistuksen. Tuonnit näyttävät sovelluksen oman esikatselun ennen tallentamista, käsin tehtyjen muutosten ristiriidat säilytetään ja viennin PIN-suojaus on edelleen voimassa. Voit poistaa yksittäisiä oikeuksia käytöstä, katkaista yhden tai kaikkien asiakkaiden yhteydet tai poistaa tekoälyavustajien etäkäytön käytöstä asetuksissa.

## Vaihtoehtoinen verkkopalvelut

Mapsake voi hakea valinnaisia tietoja Wikipediasta, OEC:stä ja Open-Meteosta, kun otat nämä toiminnot käyttöön. Pyynnöt sisältävät maan, kaupungin, koordinaatit tai muun paikan, jota tarvitaan pyydetyn artikkelin, taloustietojen tai sään palauttamiseen. Koko kartastoasi tai kuvakirjastoasi ei lähetetä. Kukin palveluntarjoaja käsittelee tavanomaisia verkkotietoja omien ehtojensa mukaisesti.

Valinnainen Frankfurter-yhteys lataa julkisen valuuttakurssitaulukon vain, kun päivität tiedot. Summaasi, valittuja valuuttoja tai matkatietojasi ei lähetetä. Voit poistaa yhteyden käytöstä asetuksissa ja jatkaa aiemmin ladattujen kurssien käyttöä ilman verkkoyhteyttä. Frankfurter vastaanottaa tavanomaisia verkkotietoja, kuten IP-osoitteesi.

Jos yhdistät itse ylläpitämäsi Immich-palvelimen tai tuetun tuontipalvelun, Mapsake ottaa yhteyttä valitsemaasi palveluun vain pyytämääsi toimintoa varten. Käyttöoikeustunnukset ja palvelimen tunnistetiedot säilytetään alustan suojaamassa tallennustilassa silloin, kun sitä tuetaan. Tuodut tiedot näytetään esikatselussa ja yhdistetään Mapsaken ensisijaiseen tietueeseen. Yhdistetty palveluntarjoaja vastaa edelleen omasta palvelustaan ja tietosuojakäytännöistään.

Käytä Immichin kanssa HTTPS-yhteyttä aina kun mahdollista. Jos valitset HTTP-yhteyden lähiverkon yksityiseen IP-osoitteeseen, takaisinkytkentäosoitteeseen tai jompaankumpaan näistä osoittavaan `.local`-nimeen, API-avaimesi, kuvien ottopaikat ja -päivät sekä pikkukuvat siirretään salaamattomina. Käytä HTTP-yhteyttä vain luotetussa verkossa. Mapsake ei koskaan vaihda HTTPS-yhteydestä HTTP-yhteyteen eikä seuraa HTTP-yhteyttä käyttävän Immich-palvelimen uudelleenohjauksia.

## Google Kalenteri ja valitut Google Drive-fotot

Jos yhdistät Google Kalenterin, Mapsake lukee kalenteriluettelosi, jotta voit valita kalenterit. Se lukee valittujen kalenterien tulevat tapahtumat, kuten otsikot, sijainnit, päivämäärät, tilan ja oman osallistumisvastauksesi, ja ehdottaa niiden perusteella kohteita Seuraavaksi-luetteloon. Se ei koskaan luo, muokkaa tai poista Googlen tapahtumia.

Jos yhdistät Google Driven, Googlen tiedostonvalitsin rajaa käyttöoikeuden valitsemiisi valokuviin. Mapsake lukee sijainnin, kuvausajan, kameran ja korkeuden metatietoja lataamatta kuvia tai luettelematta koko Driveasi. Vaikka Googlen valittujen tiedostojen käyttöoikeus sallii tiedostojen muuttamisen, Mapsake käyttää sitä vain metatietojen lukemiseen.

Käsittely tapahtuu laitteellasi. Tapahtumien otsikot ja sijaintitekstit ovat tilapäisiä: niitä ei tallenneta synkronointitositteisiin eikä lähetetä kehittäjän palvelimille. Tunnukset pysyvät vain kyseisellä laitteella käytettävässä Avainnipussa. Tuodut paikat, päivämäärät, kuvamäärät ja kalenterin tiivistepohjaiset synkronointitositteet voidaan tallentaa matkatietoihisi ja synkronoida yksityisen iCloud-tietokantasi kautta. Jakamisella ja paikallisilla vienneillä on erilliset hallintatoiminnot. Googlesta peräisin olevat tiedot suljetaan pois tekoälyavustajien etäkäytöstä edellä kuvatulla tavalla.

### Kuka saa Google-tietoja

Apple käsittelee tuotuja paikkoja, päivämääriä, kuvamääriä ja synkronointitositteita yksityistä iCloud-synkronointia varten. Jos valitset Friends-toiminnon, julkiset linkit tai viennin, valitsemasi vastaanottajat saavat kyseiselle toiminnolle hyväksymäsi matkatietokentät. Valinnaiset verkkopalvelut saavat vain edellä kuvatut paikkakyselyt. Jos lähetät palautetta, Mapsaken tuki vastaanottaa viestisi sekä käyttöön ottamasi liitteet tai diagnostiikkaluokat. Mapsake ei myy Googlen käyttäjätietoja eikä luovuta niitä mainostajille tai tiedonvälittäjille.

### Mitä Google-tietoja suojataan

Googlen API- ja tunnuspyynnöt käyttävät HTTPS:ää tietojen salaamiseen siirron aikana. Googlen tunnistetiedot tallennetaan Applen laitteeseen sidottuun Avainnippuun ilman iCloud-Avainnipun synkronointia. Kalenteripyynnöt käyttävät tilapäistä verkkoyhteysistuntoa ilman pysyvää URL- tai evästevälimuistia. Tuodut matkatietueet ja Driven metatietovälimuisti tallennetaan sovelluksen paikalliseen tallennustilaan. Metatietovälimuisti merkitään jätettäväksi laitteen varmuuskopioiden ulkopuolelle. Yksityinen iCloud-synkronointi käyttää Applen CloudKit-käyttöoikeuksia. Vastaanottajille jäävät hallintaan kopiot, jotka päätät viedä tai jakaa.

### Google datan säilytys ja poistaminen

Kun valituissa Drive-kuvissa on käyttökelpoiset sijaintitiedot, Mapsake säilyttää laitteessa myös metatietovälimuistin. Se sisältää Drive-tiedoston tunnisteen, leveys- ja pituusasteen sekä saatavilla olevan kuvausajan, kameran valmistajan ja mallin sekä korkeuden. Välimuistin avulla Mapsake voi muodostaa paikat uudelleen ja käyttää kuvasuodattimia lukematta valittuja tiedostoja uudelleen. Välimuisti säilyy sovelluksen käynnistysten välillä ilman automaattista vanhentumisaikaa. Raakaa välimuistia ei synkronoida iCloudiin, ja Mapsake merkitsee välimuistitiedoston jätettäväksi laitteen varmuuskopioiden ulkopuolelle.

Googlesta uloskirjautuminen poistaa Mapsaken tallentaman tunnistetiedon kyseiseltä laitteelta ja estää tulevan käytön kyseisen yhteyden kautta. Se ei poista välimuistiin tallennettuja metatietoja, tuotuja matkatietueita tai synkronointitositteita. Voit perua Mapsaken käyttöoikeuden myös Google-tililläsi.

Voit tyhjentää paikallisen kuvametatietovälimuistin, myös Drive-tiedot, avaamalla Asetukset, Lisäasetukset ja Kuvatietokanta ja valitsemalla Pakota uudelleenindeksointi. Tämä tyhjentää koko kuvaindeksin mutta säilyttää merkitsemäsi paikat. Myöhempi tuonti voi muodostaa indeksin uudelleen. Myös tietojenhallinnan Poista kaikki tiedot -toiminto tyhjentää paikallisen välimuistin ja poistaa tuodut matkatietueet. Voit sen sijaan poistaa yksittäisiä tuotuja paikkoja. Nämä toimet eivät poista alkuperäisiä Google-tiedostojasi tai -tapahtumiasi, muiden laitteiden välimuisteja eivätkä viemiäsi tai jakamiasi kopioita.

Kalenterin synkronointitositteet ja yhteensopivissa lähdeseurantaversioissa tekoälydatan alkuperätositteet säilytetään yksityisten synkronoitujen asetustesi yhteydessä ilman automaattista vanhentumisaikaa. Kalenteritositteet säilyttävät lähdetunnisteiden tiivisteitä sekä tuotujen paikkojen ja päivämäärien tilannekuvia tuontipäätösten muistamiseksi. Tekoälydatan alkuperätositteet käyttävät tietuetunnisteita, paikkojen tiivisteitä ja digitaalisia sormenjälkiä estääkseen Googlesta peräisin olevien tietojen päätymisen tekoälyasiakkaille. Ne eivät sisällä alkuperäisiä valokuvia, raakoja Drive-metatietoja, tapahtumien otsikoita tai sijaintitekstejä. Tositteet voivat säilyä uloskirjautumisen, paikkojen poistamisen tai Poista kaikki tiedot -toiminnon käytön jälkeen. Poista jäljelle jääneet yksityiset iCloud-tietueet Applen sovellustietojen poistotoiminnoilla iCloud-asetuksissa ja tyhjennä vastaavat tiedot muilta laitteiltasi. Olemassa olevat varmuuskopiot, viennit ja vastaanottajien kopiot pysyvät omistajiensa hallinnassa.

Mapsake käyttää ja siirtää Googlen rajapinnoista saatuja tietoja Google API Services User Data Policy -käytännön ja sen Limited Use -vaatimusten mukaisesti. Mapsake ei käytä Googlen tietoja mainontaan tai yleiskäyttöisten tekoälymallien kouluttamiseen.

[Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy)

## Asuttu, Seuraavaksi

Jos yhdistät Yandex Diskin, Yandex hoitaa kirjautumisen ja antaa Mapsakelle lukuoikeuden koko Disk-tiliisi. Mapsake käy läpi vain valitsemasi kansion ja sen alikansiot. Se lukee kuvien GPS- ja kuvauspäivämäärätiedot. Jos GPS-tiedot puuttuvat, se lataa valitut alkuperäiset kuvat tilapäisesti lukeakseen EXIF-tiedot laitteellasi. Latauksia rajoitetaan, ja ne käsitellään yksi kerrallaan. Tilapäiset alkuperäiskuvat poistetaan lukemisen jälkeen. Kuvia tai tunnuksia ei lähetetä Mapsaken kehittäjän palvelimille.

Tunnistetiedot säilytetään laitteeseen sidotussa Avainnipussa. Tilien ja resurssien tunnisteita, johdettuja koordinaatteja, päivämääriä ja haun edistymistietoja voidaan säilyttää paikallisesti keskeytyneen tuonnin jatkamiseksi. Tuntemattomia kuvauspäivämääriä ei arvata. Tarkistat löydetyt paikat ennen niiden yhdistämistä kartastoosi, joka noudattaa nykyisiä yksityisen iCloudin ja valinnaisen jakamisen asetuksiasi. Tuonti lisää paikkoja, ei kuvia Photo Exploreriin. Yhteyden katkaiseminen säilyttää tuodut paikat ja käsin tehdyt muokkaukset. Voit perua käyttöoikeuden Yandex-tililläsi ja yhdistää uudelleen valtuutuksen vanhennuttua. Yandex käsittelee verkkopyynnöt ja tilin käytön omien tietosuojaehtojensa mukaisesti.

## Ystävät ja julkisen jakamisen

Friends ja laitteiden välinen synkronointi käyttävät Apple CloudKitiä. Julkiset kartat ja Maplight-sivut ovat erillisiä, erikseen käyttöön otettavia toimintoja. Ne näyttävät vain jakamisnäkymässä kuvatut näkymät, tilastot, likimääräiset alueet tai muut kentät. Alkuperäisiä valokuvia ei koskaan sisällytetä. Julkiset linkit voidaan perua ja asettaa vanhenemaan.

## Sovelluksen sisällä oleva palautteena

Kun lähetät tarkoituksella palautetta Mapsakesta, tukipalvelumme vastaanottaa luokan, viestin, valinnaisen yhteysosoitteen, sovelluksen ja laitteen kontekstitiedot sekä vain lomakkeessa käyttöön otetuiksi merkityt liitteet tai diagnostiikkaluokat. Diagnostiikkavaihtoehdot voivat sisältää lokeja, suorituskyky- tai lämpötietoja, iCloudin tilan, maantunnistuksen yksityiskohtia, Friends-toiminnon tilan tai muuta ongelman toistamiseen tarvittavaa aineistoa. Palautteen lähetys voi jatkua keskeytyksen jälkeen. Käytämme tietoja vain tukeen, tietoturvaan, luotettavuuteen ja tuotteen parantamiseen. Säilytämme niitä vain niin kauan kuin näihin tarkoituksiin on kohtuullisesti tarpeen emmekä lisää niitä markkinointilistalle.

Voit erikseen valita yksityiskohtaisten Movement-tietojen liittämisen palautteeseen. Tämä lähettää kehittäjälle valitun ajanjakson tarkat sijainnit ja aikaleimat sekä laitelähteet, kulkutapa-arviot, tarkkuuden, tallennetut korjaukset, asetukset ja yksityiset paikannimet. Toiminto on oletusarvoisesti pois käytöstä, huomioi jo tehdyt poistot ja pyytää vahvistuksen ennen lähetystä. Valokuvat ja tunnistetiedot jätetään pois.

## Maplight

Maplight muuntaa kuvien sijainnit likimääräisiksi valaistuiksi lähtöpisteiksi. Ennen Maplight-historian tallentamista tai synkronointia koordinaatit karkeistetaan noin 1 km:n geohash-ruudukon soluun. Yksityiset iCloud-tietueet sisältävät vain tämän likimääräisen solun, siihen vaikuttavat lähdeluokat ja varhaisimman kuvauspäivän. Ne eivät koskaan sisällä kuvapikseleitä tai kuvien alkuperäisiä koordinaatteja.

Lähdekuvan poistaminen ei poista Maplight-löytöä. Voit erikseen muodostaa Maplightin uudelleen käytettävissä olevista lähteistä tai tyhjentää sen historian. Jakaminen ystäville on oletusarvoisesti pois käytöstä, ja se lähettää vain kokonaisluvut, ei koskaan soluja, päivämääriä, lähteitä tai jalanjälkeä.

Julkinen Maplight on erillinen, erikseen käyttöön otettava näkymä. Käyttöön otettuna se julkaisee tilastoja ja laajemmin yleistettyjä soluja ilman päivämääriä, lähteitä, tarkkoja lähtöpisteitä, kuvia tai yksityistä Maplight-saavutushistoriaa. Julkinen sivu kertoo, että tulos on yleistetty yksityisyyden suojaamiseksi.

## Tämä verkkosivusto

Tämä sivusto käyttää **Google Analytics** sivukäyntien, viittaavien sivustojen ja kampanjoiden lähteiden, yleisten laite- ja selaintietojen, likimääräisen maantieteellisen sijainnin sekä esimerkiksi App Store -linkin avaamisen kaltaisten toimintojen ymmärtämiseen. Google voi käsitellä tunnisteita, evästeitä ja IP-osoitetietoja omien ehtojensa mukaisesti. Käytämme tietoja verkkosivuston arvioimiseen ja parantamiseen emmekä yhdistä niitä Mapsake-matkakartastoon.

Voit rajoittaa evästeitä selaimessasi, käyttää sisällönestoa tai Googlen selainlisäosaa Google Analyticsin käytöstä poistamiseen. Myös tavallisiin palvelinlokeihin voi lyhyeksi ajaksi tallentua pyyntötietoja, kuten IP-osoite ja aikaleima, tietoturvaa ja luotettavuutta varten.

Ilmaiset Photo Map Maker ja Photo Location Finder lukevat valittujen kuvien metatietoja selaimessasi. Kuvatiedostoja, tiedostonimiä, koordinaatteja, päivämääriä, kameratietoja, käyntikartan valintoja, lentoreittejä tai säteen koordinaatteja ei lähetetä Google Analyticsiin. Käyntikartan valinnat tallennetaan kyseisen selaimen paikalliseen tallennustilaan, kunnes tyhjennät ne.

## Verkkosivuston palautteet

Tekstin vain [verkkosivuston palautuslomake](https://mapsake.app/fi/feedback) tallentaa luokan, viestin, valinnaisen yhteysosoitteen, lähetysajan ja lähdemerkinnän Website. Se ei hyväksy tiedostoja eikä kerää sovelluslokeja, kuvatietoja, Maplight-tietoja tai muuta sovelluksen sisäistä diagnostiikkaa. Palautetta käytetään tukipyyntöihin vastaamiseen, ongelmien toistamiseen ja Mapsaken parantamiseen. Sitä ei lisätä markkinointilistalle.

Lomake käyttää **Cloudflare Turnstile** automaattisen roskapostin estämiseen. Cloudflare käsittelee tarkistuksen arviointiin tarvittavia selain- ja verkkotietoja omien tietosuojaehtojensa mukaisesti. Mapsake tarkistaa lyhytikäisen vastauksen ja käyttää IP-osoitetta tilapäisesti pyyntömäärän rajoittamiseen, mutta ei tallenna osoitetta palautetietueen yhteyteen.

## Karttatietokanta ja kuvat

Map Radius Calculator lähettää sijaintitekstin Mapsakelle vain, kun painat Haku-painiketta. Palvelin välittää tekstin OpenStreetMap Foundationin Nominatim-palvelulle välittämättä IP-osoitettasi, säilyttää palautetut paikkatulokset välimuistissa enintään seitsemän päivää eikä sisällytä kyselyä Mapsaken analytiikkaan. Voit käyttää kartan napsauttamista tai koordinaatteja ilman paikkahakua.

Sädekartta lataa karttatyylit ja karttatiilet OpenFreeMapista. Kuten muidenkin etäkarttatiilipalveluiden yhteydessä, palveluntarjoaja vastaanottaa tavanomaisia verkkopyyntötietoja, kuten IP-osoitteen, selaimen tunnistetiedon ja pyydettyjen karttatiilien alueet. Muut selaintyökalut käyttävät tämän verkkosivuston mukana toimitettuja maantieteellisiä tietoja eivätkä edellytä verkossa toimivaa karttatiilipalvelua.

## Mitä emme tehdä

- Ei mainoksia. Ei mainostietoverkkoja. Ei mainosseurantaa.
- Tietojasi ei koskaan myydä tai vuokrata.
- Ei tarvita tiliä käytön aloittaaksesi pääohjelmalla.
- Sovelluksen matkatietoihisi ei kohdisteta käyttäytymisanalytiikkaa.
- Salattua jakamista kolmannen osapuolen AI-palveluiden kanssa ei ole

## Sinun hallinta

Voit viedä, varmuuskopioida, palauttaa ja poistaa Mapsake-tietoja pysyvästi sovelluksessa. Voit perua julkiset linkit, katkaista Friends-yhteydet, poistaa verkkolisätiedot käytöstä ja perua tekoälyavustajien etäkäytön. Sovelluksen poistaminen poistaa sen paikalliset tiedot kyseiseltä laitteelta. Yksityiset iCloud-tietueet ja varmuuskopiot ovat edelleen iCloud-asetustesi ja Applen säilytyskäytäntöjen alaisia. Jos haluat pyytää palautteen tai Mapsaken tukijärjestelmiin tallennettujen muiden tietojen poistamista, ota yhteyttä alla olevaan osoitteeseen.

Kun Mapsake käyttää puolestaan toimivaa palveluntarjoajaa, tämä saa käyttää tietoja vain ilmoitettuun tarkoitukseen ja sen on suojattava tiedot tämän käytännön ja sovellettavien vaatimusten mukaisesti. Myös itse yhdistämilläsi palveluilla, kuten kolmannen osapuolen tekoälyavustajalla tai itse ylläpitämälläsi palvelimella, on omat ehtonsa. Mapsake ei koskaan anna yhdistetylle palvelulle lupaa käyttää matkatietojasi mainontaan tai asiaan kuulumattomaan profilointiin.

## Lapsia

Sovellusta ei ole suunnattu alle 13-vuotiaille lapsille, eikä se tietoisesti kerää heiltä henkilötietoja.

## Muutokset

Jos tämä tietosuojakäytäntö muuttuu, päivitämme yllä olevan päivämäärän ja julkaisemme uuden version täällä. Olennaiset muutokset näkyvät tarvittaessa myös sovelluksessa.

## Selaimessa luodut jaetut kartat

Travel Map Maker säilyttää luonnokset selaimessasi. Kun valitset jakamisen, valitut paikannimet, sijainnit, luettelotilat, kartan otsikko, teema ja projektio julkaistaan julkisena tilannekuvana. Kuka tahansa lyhyen linkin saanut voi katsella karttaa tai tarkistaa sen tuotavaksi Mapsakeen. Linkin luonut selain säilyttää julkaisun poistamiseen tarvittavan avaimen paikallisesti. Julkaisun poistaminen poistaa linkin ja sen tuonnin QR-koodin käytöstä. Aiemmin tallennetut kuvat tai tuodut kopiot pysyvät vastaanottajilla. Paikkavalintoja, otsikoita tai julkaisun poistoavaimia ei lähetetä analytiikkaan.

## Yhteystiedot

[Tuki-sivu](https://mapsake.app/fi/support)
