# Repositorycontroles

Met deze tests controleer je de samenhang van de repository: documentatielinks en navigatie, CI-configuratie en voorbeelden, testindeling en installatie van meerdere pakketten uit dezelfde bron. De tests horen bij deze ontwikkelcheckout. Ze leveren geen runtimegem en worden niet door afnemende projecten geïnstalleerd.

Regressies voor joblogs bewaken de Bash-aanroepen, native lintintegratie en gedocumenteerde consumervoorbeelden voor GitHub en GitLab. Controleer dat `Run` sluit vóór de primaire afsluiting en dat findings daarna zelfstandig inklapbaar zijn, inclusief typevolgorde, volledige diagnoses, tijdelijke-bestandsopruiming en ongewijzigde native statusprioriteit. Zie het [centrale logcontract](../README.md#joblogs) voor de gedeelde bediening en volgorde.

## Inhoudsopgave

- [Inhoudsopgave](#inhoudsopgave)
- [Uitvoeren](#uitvoeren)
  - [Shellinterpreters controleren](#shellinterpreters-controleren)
- [Onderhoud](#onderhoud)

## Uitvoeren

**Werkmap:** Repositoryroot. **Shell:** POSIX shell. **Vereisten:** Ontwikkelbundle en Git-checkout. **Invoer:** Repositorydocumentatie, configuratie, shellbron en synthetische consumerprojecten. **Wijzigt bestanden:** Tijdelijke consumerinstallaties; test-JUnit alleen bij expliciete rapportinstelling. **Verwacht resultaat:** Alle geselecteerde tests slagen.

```sh
bundle exec rake test:repository
```

`bundle exec rake test` neemt deze suite mee. Rapportlocatie en eenmalige testbootstrap volgen de [gezamenlijke testinrichting](../README.md#gezamenlijke-tooltests). Generieke helpers staan bij shared; toolspecifiek gedrag wordt bij de betreffende tool getest.

### Shellinterpreters controleren

De [statische lintcontrole](tests/shell_interpreters.rb) bewaakt de [interpreterkeuze](../lint/puppet/docs/OPERATIONAL_RULES.md#interpreter-en-shellcompatibiliteit). De [bijbehorende tests](tests/shell_interpreters_test.rb) draaien via `test:repository` en in de bestaande CI-taak `test:tools`. Een overtreding laat de taak falen. Voer de controle vanuit de repositoryroot afzonderlijk uit met de ontwikkelbundle en een Git-checkout.

```sh
bundle exec ruby .tools/repository/tests/shell_interpreters_test.rb
```

De controle leest bijgehouden en nieuwe, niet-genegeerde shellbestanden, inclusief scripts met een shellshebang, `.sh`-templates, checks en hulpfragmenten. Zij voert die bestanden niet uit. De melding benoemt het bestand en bij een extra aanroep ook het regelnummer. Commandotekst en argumenten blijven buiten de melding. De herkenning van commandoposities, paden, eenvoudige variabelen en pipes is statisch. Controleer dynamische constructies en gerenderde code volgens de [shellvalidatie](../../TESTS.md#shellvalidatie).

Het [uitzonderingsregister in de controle](tests/shell_interpreters.rb) koppelt het repositorypad aan de commandodetectie en de exacte goedgekeurde functie. De SHA-256-controle omvat de functienaam, de interpreteraanroep en de volledige functie-inhoud. De controle blijft gelden voor de rest van het bestand. Beoordeel bij een afwijking eerst de volledige wijziging. Werk de registratie pas bij na goedkeuring volgens de [uitzonderingsprocedure](../lint/puppet/docs/OPERATIONAL_RULES.md#interpreter-en-shellcompatibiliteit). Verwijder bij het vervallen van een uitzondering ook de registratie.

## Onderhoud

De gezamenlijke CLI-gedragstest binnen de bestaande structuurcontrole ontdekt alle eigen executables. Zij bewaakt dezelfde helpopties, stdout/stderr, exitstatus en afwezigheid van bestanden bij help en onbekende opties. Onderhoud deze assertions volgens het [CLI-contract en de integratiereview](../README.md#verantwoordelijkheden-en-integratie-reviewen), zodat een algemene verbetering bij alle toepasselijke tools wordt gecontroleerd.

Volg bij onderhoud ook de [gezamenlijke ontwikkelwerkwijze](../../CONTRIBUTING.md), het [testbeleid](../../TESTS.md) en het [gedeelde toolingonderhoud](../README.md#gedeeld-toolingonderhoud).

- Werk de betreffende tests hier bij wanneer workflows, package-indeling, instructies of documentatielinks veranderen. Houd toolgedrag bij de betrokken tool en deel helpers volgens het [gezamenlijke testonderhoud](../README.md#toolteststructuur-onderhouden).
- Breid de bestaande [linktests](tests/guide/links_test.rb) en gedeelde linkondersteuning uit voor navigatie. Neem nieuwe ongecommitte Markdown, relatieve doelen en ankers, en de agentroute van root via tooling naar ieder component met verwijzingen naar parents en eigen README mee. Bewijs gewijzigde controles met tijdelijke synthetische gevallen voor ontbrekende bestanden en gebroken links.
- Onderhoud de [structuur- en discoverycontroles](tests/test_structure_test.rb) volgens de [componentstructuur](../README.md#componentstructuur). Zij controleren verplichte componentbestanden, gemregistraties, CLI-locaties, uitvoerrechten, laden vanuit een andere werkmap en recursieve Rake-testselectie. Bewijs ontbrekende startbestanden en andere gewijzigde controles met synthetische fouten; componenten zonder CLI blijven geldig zonder `bin/`. Verifieer dat zowel de gezamenlijke als geraakte gerichte taken de bedoelde tests ontdekken en uitvoeren.
- Review distributietests tegen de [onafhankelijke consumerroutes](../README.md#importeren-en-distribueren), met behoud van de lokale Bundler-override voor actuele werkbestanden zonder commits. Presenteer dit niet als externe beschikbaarheid of installatie van een ongepubliceerde revisie.
- Behoud de hieronder beschreven verificatiegrenzen: YAML-controles toetsen configuratie, synthetische parser-Rake-tests taakselectie en status, Bash-logregressies presentatie en oorspronkelijke processtatus. Zij voeren hosted CI niet uit en bewijzen geen gerenderde UI. Console- en reportergedrag blijft bij de betreffende tool; controleer fout- en errorpresentatie op het platform na menselijke publicatie.

De link- en navigatiecontroles nemen ook nieuwe, niet-gecommitte Markdown mee en bewaken de instructieketen van root via tooling naar de componenten, met terugverwijzingen en eigen README’s. Zij volgen de [Markdownafspraken](../lint/puppet/docs/DOCUMENTATION_RULES.md#markdown): repositorylinks zijn relatief, ook in voorbeelden en meegedistribueerde Markdown. Vaste repository- of branch-URL’s maken een checkout afhankelijk van een andere bron en horen daar niet thuis.

De distributietests gebruiken onafhankelijke consumerbundles en controleren de pathbron en Git-gemspecselectie. De Git-test gebruikt de huidige werkbestanden via een lokale Bundler-override, zonder commits te maken. Zij bewijst geen externe bereikbaarheid of installatie van een nog niet gepubliceerde revisie.

De YAML-tests controleren configuratiecontracten; zij voeren GitHub of GitLab niet uit. De parser-Rake-tests controleren de repositorytaak en het consumervoorbeeld met synthetische manifests: bestandsselectie, dezelfde succes- en foutstatus met en zonder rapport, behoud van bestaande rapporten, lege selecties en rapportagefouten.

De logregressies voeren de bestaande Bash-stappen met synthetische commando’s uit: installatie vóór Bundler, oorspronkelijke pipelinecodes, conversieproblemen, checkoutwijzigingen, groepering en het stoppen van activiteit bij onderbreking. De dekkingscontrole houdt aanroepen en rapportpublicatie in workflow en beide CI-voorbeelden bij elkaar.

Console- en reportercontracten blijven bij de betreffende tool. Lokale script- en XML-controles bewijzen geen gerenderde GitHub-/GitLab-weergave; beoordeel die afzonderlijk na publicatie.
